-- | The token machine (Mackie 2017, Definition 2 and the node definitions).
--
-- A token (m, i, s, d) travels over a fixed network. Each node inspects the
-- token at the port of arrival, transforms it and sends it out of another
-- port. Every transformation has an inverse, so the machine is reversible:
-- starting from an answer at the root runs the computation backwards
-- (see 'runBackward').
--
-- Two points the paper leaves implicit, fixed here by replaying the paper's
-- trace of @iter 2 (λx.Sx) 3@:
--
-- * The counters never look at the data stack; they route by the top pair
--   (c₁, c₂) of the i stack alone. Going down, c′ sends the token to the step
--   function while c₂ ≠ 0 and to the base when c₂ = 0 (where (c₁, 0) is
--   replaced by the bare number c₁). Going up, c sends it to the previous
--   step while c₁ ≠ 0 and out to I when c₁ = 0.
-- * t_j moves whatever is on top of i (a pair, or a bare number inside the
--   base) into s[j]; the paper only defines it on pairs.
--
-- 'Config' chooses the S rules: the paper's Section 3 rules (the default),
-- or the shared question of Section 5 ('cfgShare', the C backend's
-- @-DSHARE_SUCC@), where a question passes S unchanged and an answer is
-- incremented on its way back.
module Machine
  ( DElem (..)
  , IElem (..)
  , Dir (..)
  , Token (..)
  , Stats (..)
  , Config (..)
  , defaultConfig
  , initialToken
  , run
  , runWith
  , runBackward
  , runBackwardWith
  , runNat
  , runNatWith
  , traceRun
  , traceRunWith
  , step
  , measure
  , emptyStats
    -- * The answer→question jump (Mackie 1995, Section 5)
  , JStats (..)
  , runJump
  , answerJourneys
  ) where

import qualified Data.IntMap.Strict as IM

import Net

-- | Data stack element: a question ∗ or an answer n.
data DElem = Q | A Integer
  deriving (Eq, Show)

-- | Iterator stack element: a count, or a pair of counters.
data IElem = INum Integer | IPair Integer Integer
  deriving (Eq, Show)

data Dir = L | R
  deriving (Eq, Show)

data Token = Token
  { tokM :: [Dir]
  , tokI :: [IElem]
  , tokS :: IM.IntMap [IElem]
  , tokD :: [DElem]
  } deriving (Eq, Show)

-- | Statistics of a run. The peaks are taken over every token the run
-- passes through, including the first; the C code's @-DMEMSTATS@ computes
-- the @stPeak*@ fields the same way.
data Stats = Stats
  { stJumps     :: !Int   -- ^ number of edges travelled
  , stMaxM      :: !Int
  , stMaxI      :: !Int   -- ^ maximum height of i plus all the s stacks
  , stMaxD      :: !Int
  , stPeakIWords :: !Int  -- ^ peak words in i (a pair is 2 words, a count 1)
  , stPeakSWords :: !Int  -- ^ peak words in all the s stacks together
  , stPeakBits  :: !Int   -- ^ peak size of the whole token at one moment:
                          --   one bit per m entry plus 64 per word of i, s, d
  , stMaxSStack :: !Int   -- ^ peak height of the fullest single s stack
  } deriving (Eq, Show)

emptyStats :: Stats
emptyStats = Stats (-1) 0 0 0 0 0 0 0

-- | Which rules the S node uses.
newtype Config = Config
  { cfgShare :: Bool  -- ^ Section 5: S reuses its result's question
  } deriving (Eq, Show)

-- | The rules of Section 3.
defaultConfig :: Config
defaultConfig = Config False

initialToken :: Token
initialToken = Token [] [] IM.empty [Q]

-- | One step: the token arrives at a port of a node; return the port it
-- leaves from and the new token.
step :: Config -> Kind -> Int -> Token -> Either String (Int, Token)
step cfg kind port tok@(Token m i s d) = case (kind, port) of
  -- Value node n: collect n on a question, drop it off on an answer.
  (KNum n, 0) -> case d of
    Q : d'            -> ok 0 tok { tokD = A n : d' }
    A k : d' | k == n -> ok 0 tok { tokD = Q : d' }
    _ -> bad

  -- Successor, Section 5: the argument is asked with the result's question.
  (KSucc, 0) | cfgShare cfg -> case d of
    Q : _               -> ok 1 tok
    A k : d' | k > 0    -> ok 1 tok { tokD = A (k - 1) : d' }
    _ -> bad
  (KSucc, 1) | cfgShare cfg -> case d of
    A k : d'            -> ok 0 tok { tokD = A (k + 1) : d' }
    Q : _               -> ok 0 tok
    _ -> bad

  -- Successor (s₁, s₂ and their inverses).
  (KSucc, 0) -> case d of
    Q : _               -> ok 1 tok { tokD = Q : d }                      -- s₁
    A k : d' | k > 0    -> ok 1 tok { tokD = A (k - 1) : Q : d' }         -- s₂*
    _ -> bad
  (KSucc, 1) -> case d of
    A k : Q : d'        -> ok 0 tok { tokD = A (k + 1) : d' }             -- s₂
    Q : Q : d'          -> ok 0 tok { tokD = Q : d' }                     -- s₁*
    _ -> bad

  -- Multiplexer: λ, application, pairs and let.
  (KMux, 0) -> case m of
    L : m' -> ok 1 tok { tokM = m' }
    R : m' -> ok 2 tok { tokM = m' }
    []     -> bad
  (KMux, 1) -> ok 0 tok { tokM = L : m }
  (KMux, 2) -> ok 0 tok { tokM = R : m }

  -- Iterator I: 0 = count term, 1 = parent, 2 = counter.
  (KIterI, 1) -> ok 0 tok { tokD = Q : d }                                 -- i₁
  (KIterI, 0) -> case d of
    A n : d' -> ok 2 tok { tokI = INum n : i, tokD = d' }                  -- i₂
    Q : d'   -> ok 1 tok { tokD = d' }                                     -- i₁*
    _ -> bad
  (KIterI, 2) -> case i of
    INum n : i' -> ok 0 tok { tokI = i', tokD = A n : d }                  -- i₂*
    _ -> bad

  -- Counter c: 0 = K, 1 = A (from I), 2 = S (argument of a step).
  (KCnt, 1) -> case i of
    INum n : i' -> ok 0 tok { tokI = IPair 0 n : i' }                      -- z
    _ -> bad
  (KCnt, 2) -> case i of
    IPair a b : i' -> ok 0 tok { tokI = IPair (a + 1) b : i' }             -- s
    _ -> bad
  (KCnt, 0) -> case i of
    IPair 0 b : i' -> ok 1 tok { tokI = INum b : i' }                      -- z*
    IPair a b : i' -> ok 2 tok { tokI = IPair (a - 1) b : i' }             -- s*
    _ -> bad

  -- Counter c′: 0 = K, 1 = R (result of a step), 2 = B (base).
  (KCnt', 1) -> case i of
    IPair a b : i' -> ok 0 tok { tokI = IPair a (b + 1) : i' }             -- s′
    _ -> bad
  (KCnt', 2) -> case i of
    INum a : i' -> ok 0 tok { tokI = IPair a 0 : i' }                      -- z′
    _ -> bad
  (KCnt', 0) -> case i of
    IPair a 0 : i' -> ok 2 tok { tokI = INum a : i' }                      -- z′*
    IPair a b : i' -> ok 1 tok { tokI = IPair a (b - 1) : i' }             -- s′*
    _ -> bad

  -- t_j: leaving the scope of iterator j saves its state; entering restores it.
  (KTag j, 1) -> case i of
    e : i' -> ok 0 tok { tokI = i', tokS = IM.insertWith (++) j [e] s }    -- t_j
    [] -> bad
  (KTag j, 0) -> case IM.findWithDefault [] j s of
    e : rest -> ok 1 tok { tokI = e : i, tokS = IM.insert j rest s }       -- t_j*
    [] -> bad

  -- t node with a known base count n (Section 5): nothing is saved.
  (KTagK _ n, 1) -> case i of
    INum k : i' | k == n -> ok 0 tok { tokI = i' }
    _ -> bad
  (KTagK _ n, 0) -> ok 1 tok { tokI = INum n : i }

  _ -> bad
  where
    ok p t = Right (p, t)
    bad = Left ("stuck at " ++ show kind ++ " port " ++ show port ++ " with " ++ show tok)

measure :: Token -> Stats -> Stats
measure (Token m i s d) (Stats j mm mi md piw psw pb ms) =
  Stats (j + 1) (max mm lm) (max mi (length i + sum (map length ss))) (max md ld)
        (max piw iw) (max psw sw) (max pb (lm + 64 * (iw + sw + ld)))
        (maximum (ms : map length ss))
  where
    ss = IM.elems s
    lm = length m
    ld = length d
    iw = words' i
    sw = sum (map words' ss)
    words' = sum . map size
    size (INum _) = 1
    size (IPair _ _) = 2

-- | Run from a start token until the token returns to the root.
runFrom :: Config -> Int -> Net -> Token -> Either String (Token, Stats)
runFrom cfg fuel net tok0 = go fuel (target net (0, 0)) tok0 (measure tok0 emptyStats)
  where
    go 0 _ _ _ = Left "out of fuel"
    go f (n, p) tok st = case IM.lookup n (netNodes net) of
      Just KRoot -> Right (tok, st)
      Just k -> do
        (q, tok') <- step cfg k p tok
        go (f - 1) (target net (n, q)) tok' (measure tok' st)
      Nothing -> Left ("no node " ++ show n)

-- | Run a program forwards, starting from (ε, ε, ε, ∗ : ε).
run :: Int -> Net -> Either String (Token, Stats)
run = runWith defaultConfig

runWith :: Config -> Int -> Net -> Either String (Token, Stats)
runWith cfg fuel net = runFrom cfg fuel net initialToken

-- | Run backwards: start from the answer (ε, ε, ε, n : ε); a correct
-- reversible run must end at the initial question (ε, ε, ε, ∗ : ε).
runBackward :: Int -> Net -> Integer -> Either String (Token, Stats)
runBackward = runBackwardWith defaultConfig

runBackwardWith :: Config -> Int -> Net -> Integer -> Either String (Token, Stats)
runBackwardWith cfg fuel net n = runFrom cfg fuel net initialToken { tokD = [A n] }

-- | Run forwards and check that the final token is (ε, ε, ε, n : ε).
runNat :: Int -> Net -> Either String (Integer, Stats)
runNat = runNatWith defaultConfig

runNatWith :: Config -> Int -> Net -> Either String (Integer, Stats)
runNatWith cfg fuel net = do
  (tok, st) <- runWith cfg fuel net
  case tok of
    Token [] [] s [A n] | all null (IM.elems s) -> Right (n, st)
    _ -> Left ("run ended with a malformed token: " ++ show tok)

-- | The sequence of (arrival port, token) pairs, for comparing with the
-- traces printed in the paper. The last entry is the arrival at the root.
traceRun :: Int -> Net -> [(Port, Kind, Token)]
traceRun = traceRunWith defaultConfig

traceRunWith :: Config -> Int -> Net -> [(Port, Kind, Token)]
traceRunWith cfg fuel net = go fuel (target net (0, 0)) initialToken
  where
    go 0 _ _ = []
    go f (n, p) tok = case IM.lookup n (netNodes net) of
      Just KRoot -> [((n, p), KRoot, tok)]
      Just k -> ((n, p), k, tok) : case step cfg k p tok of
        Right (q, tok') -> go (f - 1) (target net (n, q)) tok'
        Left _ -> []
      Nothing -> []

-- The answer→question jump ---------------------------------------------------

-- | A return record of the jump machine: where the answer goes back to,
-- the token's m, i and s as they were when the question was asked, and
-- (with the shared question at S) the number of S nodes the question has
-- passed since, which the answer must be increased by.
data Record = Record
  { recResume :: Port
  , recM      :: [Dir]
  , recI      :: [IElem]
  , recS      :: IM.IntMap [IElem]
  , recSucc   :: !Integer
  }

-- | Statistics of a jump run.
data JStats = JStats
  { jsJumps      :: !Int  -- ^ steps, counting each answer jump as one
  , jsJourneys   :: !Int  -- ^ answer jumps taken
  , jsMaxRecords :: !Int  -- ^ peak depth of the record stack
  , jsMaxM       :: !Int
  , jsMaxD       :: !Int
  , jsPeakBits   :: !Int  -- ^ peak of the live token (as 'stPeakBits'),
                          --   not counting the records
  } deriving (Eq, Show)

-- | Run with the answer→question jump (Mackie 1995, Section 5; thesis
-- Section 6.4.3). A question pushes a return record: at the root, at I
-- when it asks for the count (i₁), and at S when it asks for its argument
-- (s₁; with the shared question S asks nothing, and instead counts itself
-- in the top record). When an answer is produced (a number node answering a
-- question, or S's s₂), the top record is popped, m, i and s are restored
-- from it, and the token jumps to the record's port with the answer
-- instead of travelling back. The path back is the reverse of a
-- well-balanced path, so the token would have arrived there with the same
-- m, i and s and the same d. The jump is one step. The run is not
-- reversible.
runJump :: Config -> Int -> Net -> Either String (Integer, JStats)
runJump cfg fuel net = go fuel (target net (0, 0)) initialToken [root] (JStats 0 0 1 0 1 64)
  where
    root = Record (0, 0) [] [] IM.empty 0
    go 0 _ _ _ _ = Left "out of fuel"
    go f (n, p) tok rs st = case IM.lookup n (netNodes net) of
      Just KRoot -> case tok of
        Token [] [] s [A v] | all null (IM.elems s), null rs -> Right (v, st)
        _ -> Left ("jump run ended with a malformed token: " ++ show tok)
      Just k -> do
        (q, tok') <- step cfg k p tok
        let rs1 = case asks cfg k p (tokD tok) of
              AskRecord port -> Record (n, port) (tokM tok) (tokI tok) (tokS tok) 0 : rs
              AskCount | r : rest <- rs -> r { recSucc = recSucc r + 1 } : rest
              _ -> rs
            st1 = st { jsJumps = jsJumps st + 1 }
        if not (produces cfg k p (tokD tok))
          then go (f - 1) (target net (n, q)) tok' rs1 (sample tok' (length rs1) st1)
          else case (rs1, tokD tok') of
            (r : rest, A v : d') ->
              let tokJ = Token (recM r) (recI r) (recS r) (A (v + recSucc r) : d')
              in go (f - 1) (recResume r) tokJ rest
                    (sample tokJ (length rest) st1 { jsJourneys = jsJourneys st1 + 1 })
            ([], _) -> Left ("jump: an answer with no record at " ++ show (n, p))
            _ -> Left "jump: no answer after an answer step"
      Nothing -> Left ("no node " ++ show n)
    sample (Token m i s d) nr st = st
      { jsMaxRecords = max (jsMaxRecords st) nr
      , jsMaxM = max (jsMaxM st) (length m)
      , jsMaxD = max (jsMaxD st) (length d)
      , jsPeakBits = max (jsPeakBits st) (length m + 64 * (iw i + sum (map iw (IM.elems s)) + length d))
      }
    iw = sum . map (\e -> case e of INum _ -> 1; IPair _ _ -> 2)

data Ask = AskRecord Int | AskCount | NoAsk

-- | Does a step ask a question? With a record whose answer returns to the
-- given port of the same node (I: its count port; S: its argument port),
-- or, for S with the shared question, by counting itself in the top record.
asks :: Config -> Kind -> Int -> [DElem] -> Ask
asks cfg k p d = case (k, p, d) of
  (KIterI, 1, _)    -> AskRecord 0
  (KSucc, 0, Q : _) -> if cfgShare cfg then AskCount else AskRecord 1
  _                 -> NoAsk

-- | Does a step produce an answer (on the token it arrives with)?
produces :: Config -> Kind -> Int -> [DElem] -> Bool
produces cfg k p d = case (k, p, d) of
  (KNum _, 0, Q : _)      -> True
  (KSucc, 1, A _ : Q : _) -> not (cfgShare cfg)
  _                       -> False

-- | Is a step the arrival of an answer at the port its question was asked
-- from (where the jump machine resumes)?
arrives :: Config -> Kind -> Int -> [DElem] -> Bool
arrives cfg k p d = case (k, p, d) of
  (KIterI, 0, A _ : _)    -> True
  (KSucc, 1, A _ : Q : _) -> not (cfgShare cfg)
  _                       -> False

-- | The answer journeys of an ordinary (reversible) run: the same records
-- as 'runJump', kept alongside the run. A journey starts when an answer is
-- produced and ends when the answer arrives where its question was asked
-- (or at the root). On its way back an answer can re-enter an iterator,
-- which asks for its count again; that question and its answer happen
-- inside the outer journey, which the jump machine skips as a whole. So
-- only outermost journeys count. Returns (steps, journeys, steps spent on
-- journeys), where the steps of a journey are the edges the answer
-- travels: from the step that produced it up to its arrival. The jump run
-- takes @steps - journey steps + journeys@ steps, with one answer jump per
-- journey.
answerJourneys :: Config -> Int -> Net -> Either String (Int, Int, Int)
answerJourneys cfg fuel net = go fuel (target net (0, 0)) initialToken [Nothing] 0 0 0
  where
    go 0 _ _ _ _ _ _ = Left "out of fuel"
    go f (n, p) tok rs t nj sj = case IM.lookup n (netNodes net) of
      Just KRoot -> case rs of
        [Just tp] -> Right (t, nj + 1, sj + t - tp)
        _ -> Left "answerJourneys: the root's record is not answered at the end"
      Just k -> do
        let d = tokD tok
        -- the arrival closes the top record's journey
        (rs1, nj1, sj1) <- if arrives cfg k p d
          then case rs of
            Just tp : rest
              | any isJust' rest -> Right (rest, nj, sj)            -- nested
              | otherwise        -> Right (rest, nj + 1, sj + t - tp)
            _ -> Left ("answerJourneys: arrival without an answered record at " ++ show (n, p))
          else Right (rs, nj, sj)
        let rs2 = case asks cfg k p d of
              AskRecord _ -> Nothing : rs1
              _ -> rs1
            rs3 | produces cfg k p d, _ : rest <- rs2 = Just t : rest
                | otherwise = rs2
        (q, tok') <- step cfg k p tok
        go (f - 1) (target net (n, q)) tok' rs3 (t + 1) nj1 sj1
      Nothing -> Left ("no node " ++ show n)
    isJust' (Just _) = True
    isJust' Nothing = False
