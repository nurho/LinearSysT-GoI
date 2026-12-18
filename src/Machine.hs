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
    -- * Rules by name, and the machine as a stream of steps (for traces)
  , Rule (..)
  , ruleName
  , ruleDescription
  , allRules
  , stepRule
  , RStep (..)
  , Walk (..)
  , walk
  , measure
  , emptyStats
    -- * The answer→question jump (Mackie 1995, Section 5)
  , JStats (..)
  , Record (..)
  , JStep (..)
  , walkJump
  , Event (..)
  , stepEvents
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

-- | The rules of the machine, by the paper's names where it gives them
-- (Mackie 2017, pp. 5-7: n, s₁, s₂, l, r, i₁, i₂, z, s, z′, s′, t_j and
-- their inverses, written with a star). Section 5's shared-question rules
-- of S and its known-base t node have no names in the paper; they are the
-- names of the rules they replace, marked "§5".
data Rule
  = RN | RNInv                          -- ^ n, n*: collect n, drop it off
  | RS1 | RS2 | RS1Inv | RS2Inv         -- ^ s₁, s₂, s₁*, s₂*
  | RSQ | RSA | RSQInv | RSAInv         -- ^ S with the shared question (§5)
  | RL | RR | RLInv | RRInv             -- ^ multiplexer: l, r, l*, r*
  | RI1 | RI2 | RI1Inv | RI2Inv         -- ^ iterator: i₁, i₂, i₁*, i₂*
  | RZ | RSc | RZInv | RScInv           -- ^ counter c: z, s, z*, s*
  | RZ' | RS' | RZ'Inv | RS'Inv         -- ^ counter c′: z′, s′, z′*, s′*
  | RT Int | RTInv Int                  -- ^ t_j, t_j*
  | RTK Int | RTKInv Int                -- ^ t_j with a known base count (§5)
  deriving (Eq, Show)

-- | The rule's name as the paper writes it (t nodes with their index).
ruleName :: Rule -> String
ruleName r = case r of
  RN -> "n"; RNInv -> "n*"
  RS1 -> "s₁"; RS2 -> "s₂"; RS1Inv -> "s₁*"; RS2Inv -> "s₂*"
  RSQ -> "s₁ §5"; RSA -> "s₂ §5"; RSQInv -> "s₁* §5"; RSAInv -> "s₂* §5"
  RL -> "l"; RR -> "r"; RLInv -> "l*"; RRInv -> "r*"
  RI1 -> "i₁"; RI2 -> "i₂"; RI1Inv -> "i₁*"; RI2Inv -> "i₂*"
  RZ -> "z"; RSc -> "s"; RZInv -> "z*"; RScInv -> "s*"
  RZ' -> "z′"; RS' -> "s′"; RZ'Inv -> "z′*"; RS'Inv -> "s′*"
  RT j -> "t" ++ sub j; RTInv j -> "t" ++ sub j ++ "*"
  RTK j -> "t" ++ sub j ++ " §5"; RTKInv j -> "t" ++ sub j ++ "* §5"
  where sub = map (\c -> toEnum (fromEnum c - fromEnum '0' + 0x2080)) . show

-- | A short description of what the rule does to the token.
ruleDescription :: Rule -> String
ruleDescription r = case r of
  RN -> "number n: a question collects the value (∗ on d becomes n)"
  RNInv -> "number n, backwards: the answer drops off its value (n on d becomes ∗)"
  RS1 -> "S: the question goes on to the argument, pushing ∗ on d"
  RS2 -> "S: the argument's answer k comes back as k+1, popping the ∗ below it"
  RS1Inv -> "S, backwards: the question comes back from the argument, popping its ∗"
  RS2Inv -> "S, backwards: the answer k+1 goes back to the argument as k, pushing ∗"
  RSQ -> "S with the shared question (§5): the question goes on unchanged"
  RSA -> "S with the shared question (§5): the answer k comes back as k+1"
  RSQInv -> "S with the shared question (§5), backwards: the question comes back unchanged"
  RSAInv -> "S with the shared question (§5), backwards: the answer k+1 goes back as k"
  RL -> "multiplexer: arriving from the left (l), push L on m and leave by the principal port"
  RR -> "multiplexer: arriving from the right (r), push R on m and leave by the principal port"
  RLInv -> "multiplexer: L on top of m; pop it and leave to the left (l)"
  RRInv -> "multiplexer: R on top of m; pop it and leave to the right (r)"
  RI1 -> "iterator I: its result is asked for; ask the count term, pushing ∗ on d"
  RI2 -> "iterator I: the count n arrives; move it from d to i and go to the counter"
  RI1Inv -> "iterator I, backwards: the count's question comes back, popping ∗"
  RI2Inv -> "iterator I, backwards: the count n goes back from i to d"
  RZ -> "counter c: the count n arrives from I; it becomes the pair (0, n) on i"
  RSc -> "counter c: back from a step's argument; (c₁, c₂) becomes (c₁+1, c₂)"
  RZInv -> "counter c: (0, n) on i; it becomes n and the token goes out to I"
  RScInv -> "counter c: (c₁, c₂) with c₁ > 0; it becomes (c₁−1, c₂), into the previous step"
  RZ' -> "counter c′: back from the base with the bare count n; it becomes (n, 0)"
  RS' -> "counter c′: back from a step's result; (c₁, c₂) becomes (c₁, c₂+1)"
  RZ'Inv -> "counter c′: (n, 0) on i; it becomes the bare count n, into the base"
  RS'Inv -> "counter c′: (c₁, c₂) with c₂ > 0; it becomes (c₁, c₂−1), into the step"
  RT j -> "t node " ++ show j ++ ": leaving the iterator's scope, move the top of i to s[" ++ show j ++ "]"
  RTInv j -> "t node " ++ show j ++ ": coming back, move the top of s[" ++ show j ++ "] back to i"
  RTK j -> "t node " ++ show j ++ ", known base count n (§5): leaving, pop n from i (nothing is saved)"
  RTKInv j -> "t node " ++ show j ++ ", known base count n (§5): coming back, push n on i"

-- | Every rule, with the t rules for stacks 0 .. tags−1.
allRules :: Int -> [Rule]
allRules tags =
  [ RN, RNInv, RS1, RS2, RS1Inv, RS2Inv, RSQ, RSA, RSQInv, RSAInv, RL, RR, RLInv, RRInv
  , RI1, RI2, RI1Inv, RI2Inv, RZ, RSc, RZInv, RScInv, RZ', RS', RZ'Inv, RS'Inv ]
  ++ concat [ [RT j, RTInv j, RTK j, RTKInv j] | j <- [0 .. tags - 1] ]

-- | One step: the token arrives at a port of a node; return the port it
-- leaves from and the new token. This is 'stepRule' without the rule's name.
step :: Config -> Kind -> Int -> Token -> Either String (Int, Token)
step cfg kind port tok = case stepRule cfg kind port tok of
  Right (_, q, t) -> Right (q, t)
  Left e -> Left e
{-# INLINE step #-}

-- | One step, naming the rule that fired. The only definition of the rules.
stepRule :: Config -> Kind -> Int -> Token -> Either String (Rule, Int, Token)
stepRule cfg kind port tok@(Token m i s d) = case (kind, port) of
  -- Value node n: collect n on a question, drop it off on an answer.
  (KNum n, 0) -> case d of
    Q : d'            -> ok RN 0 tok { tokD = A n : d' }
    A k : d' | k == n -> ok RNInv 0 tok { tokD = Q : d' }
    _ -> bad

  -- Successor, Section 5: the argument is asked with the result's question.
  (KSucc, 0) | cfgShare cfg -> case d of
    Q : _               -> ok RSQ 1 tok
    A k : d' | k > 0    -> ok RSAInv 1 tok { tokD = A (k - 1) : d' }
    _ -> bad
  (KSucc, 1) | cfgShare cfg -> case d of
    A k : d'            -> ok RSA 0 tok { tokD = A (k + 1) : d' }
    Q : _               -> ok RSQInv 0 tok
    _ -> bad

  -- Successor (s₁, s₂ and their inverses).
  (KSucc, 0) -> case d of
    Q : _               -> ok RS1 1 tok { tokD = Q : d }                  -- s₁
    A k : d' | k > 0    -> ok RS2Inv 1 tok { tokD = A (k - 1) : Q : d' }  -- s₂*
    _ -> bad
  (KSucc, 1) -> case d of
    A k : Q : d'        -> ok RS2 0 tok { tokD = A (k + 1) : d' }         -- s₂
    Q : Q : d'          -> ok RS1Inv 0 tok { tokD = Q : d' }              -- s₁*
    _ -> bad

  -- Multiplexer: λ, application, pairs and let.
  (KMux, 0) -> case m of
    L : m' -> ok RLInv 1 tok { tokM = m' }
    R : m' -> ok RRInv 2 tok { tokM = m' }
    []     -> bad
  (KMux, 1) -> ok RL 0 tok { tokM = L : m }
  (KMux, 2) -> ok RR 0 tok { tokM = R : m }

  -- Iterator I: 0 = count term, 1 = parent, 2 = counter.
  (KIterI, 1) -> ok RI1 0 tok { tokD = Q : d }                             -- i₁
  (KIterI, 0) -> case d of
    A n : d' -> ok RI2 2 tok { tokI = INum n : i, tokD = d' }              -- i₂
    Q : d'   -> ok RI1Inv 1 tok { tokD = d' }                              -- i₁*
    _ -> bad
  (KIterI, 2) -> case i of
    INum n : i' -> ok RI2Inv 0 tok { tokI = i', tokD = A n : d }           -- i₂*
    _ -> bad

  -- Counter c: 0 = K, 1 = A (from I), 2 = S (argument of a step).
  (KCnt, 1) -> case i of
    INum n : i' -> ok RZ 0 tok { tokI = IPair 0 n : i' }                   -- z
    _ -> bad
  (KCnt, 2) -> case i of
    IPair a b : i' -> ok RSc 0 tok { tokI = IPair (a + 1) b : i' }         -- s
    _ -> bad
  (KCnt, 0) -> case i of
    IPair 0 b : i' -> ok RZInv 1 tok { tokI = INum b : i' }                -- z*
    IPair a b : i' -> ok RScInv 2 tok { tokI = IPair (a - 1) b : i' }      -- s*
    _ -> bad

  -- Counter c′: 0 = K, 1 = R (result of a step), 2 = B (base).
  (KCnt', 1) -> case i of
    IPair a b : i' -> ok RS' 0 tok { tokI = IPair a (b + 1) : i' }         -- s′
    _ -> bad
  (KCnt', 2) -> case i of
    INum a : i' -> ok RZ' 0 tok { tokI = IPair a 0 : i' }                  -- z′
    _ -> bad
  (KCnt', 0) -> case i of
    IPair a 0 : i' -> ok RZ'Inv 2 tok { tokI = INum a : i' }               -- z′*
    IPair a b : i' -> ok RS'Inv 1 tok { tokI = IPair a (b - 1) : i' }      -- s′*
    _ -> bad

  -- t_j: leaving the scope of iterator j saves its state; entering restores it.
  (KTag j, 1) -> case i of
    e : i' -> ok (RT j) 0 tok { tokI = i', tokS = IM.insertWith (++) j [e] s }  -- t_j
    [] -> bad
  (KTag j, 0) -> case IM.findWithDefault [] j s of
    e : rest -> ok (RTInv j) 1 tok { tokI = e : i, tokS = IM.insert j rest s }  -- t_j*
    [] -> bad

  -- t node with a known base count n (Section 5): nothing is saved.
  (KTagK j n, 1) -> case i of
    INum k : i' | k == n -> ok (RTK j) 0 tok { tokI = i' }
    _ -> bad
  (KTagK j n, 0) -> ok (RTKInv j) 1 tok { tokI = INum n : i }

  _ -> bad
  where
    ok r p t = Right (r, p, t)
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

-- | One step of the reversible machine: the token arrived at port 'rsIn'
-- of node 'rsNode', rule 'rsRule' fired, and the token left by port
-- 'rsOut' and travelled along the edge to 'rsTo', carrying 'rsToken'.
data RStep = RStep
  { rsNode  :: !Int
  , rsKind  :: Kind
  , rsIn    :: !Int
  , rsRule  :: Rule
  , rsOut   :: !Int
  , rsTo    :: Port
  , rsToken :: Token
  }

-- | A run as a stream of steps, ending with what the run returns.
data Walk s r = s :> Walk s r | Halt r

infixr 5 :>

-- | The reversible machine from a start token, step by step, until the
-- token returns to the root (or gets stuck, or runs out of fuel).
-- 'runFrom' and so 'run', 'runBackward' and 'runNat' are folds over it,
-- and the exported traces are read from it.
walk :: Config -> Int -> Net -> Token -> Walk RStep (Either String Token)
walk cfg fuel net tok0 = go fuel (target net (0, 0)) tok0
  where
    go 0 _ _ = Halt (Left "out of fuel")
    go f (n, p) tok = case IM.lookup n (netNodes net) of
      Just KRoot -> Halt (Right tok)
      Just k -> case stepRule cfg k p tok of
        Right (r, q, tok') ->
          let to = target net (n, q)
          in RStep n k p r q to tok' :> go (f - 1) to tok'
        Left e -> Halt (Left e)
      Nothing -> Halt (Left ("no node " ++ show n))

-- | Run from a start token until the token returns to the root.
runFrom :: Config -> Int -> Net -> Token -> Either String (Token, Stats)
runFrom cfg fuel net tok0 = go (measure tok0 emptyStats) (walk cfg fuel net tok0)
  where
    go !st (s :> rest) = go (measure (rsToken s) st) rest
    go st (Halt r) = fmap (\t -> (t, st)) r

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
-- reversible. It is a fold over 'walkJump'.
runJump :: Config -> Int -> Net -> Either String (Integer, JStats)
runJump cfg fuel net = go (JStats 0 0 1 0 1 64) (walkJump cfg fuel net)
  where
    go !st (s :> rest) =
      let st1 = st { jsJumps = jsJumps st + 1
                   , jsJourneys = jsJourneys st + maybe 0 (const 1) (jtJumped s) }
      in go (sample (jtToken s) (length (jtRecords s)) st1) rest
    go st (Halt r) = fmap (\v -> (v, st)) r
    sample (Token m i s d) nr st = st
      { jsMaxRecords = max (jsMaxRecords st) nr
      , jsMaxM = max (jsMaxM st) (length m)
      , jsMaxD = max (jsMaxD st) (length d)
      , jsPeakBits = max (jsPeakBits st) (length m + 64 * (iw i + sum (map iw (IM.elems s)) + length d))
      }
    iw = sum . map (\e -> case e of INum _ -> 1; IPair _ _ -> 2)

-- | One step of the jump machine. As 'RStep', plus what the step did to
-- the records: a question pushed a record ('jtPushed'); with the shared
-- question, S counted itself in the top record ('jtCounted'); an answer
-- popped a record ('jtJumped') and the token jumped to the record's port
-- with m, i and s restored from it, instead of travelling the edge. 'jtTo'
-- and 'jtToken' are where the token arrives next and with what, and
-- 'jtRecords' is the record stack after the step, top first.
data JStep = JStep
  { jtNode    :: !Int
  , jtKind    :: Kind
  , jtIn      :: !Int
  , jtRule    :: Rule
  , jtOut     :: !Int
  , jtPushed  :: Maybe Record
  , jtCounted :: Bool
  , jtJumped  :: Maybe Record
  , jtTo      :: Port
  , jtToken   :: Token
  , jtRecords :: [Record]
  }

-- | The jump machine, step by step (see 'runJump', which folds over it).
walkJump :: Config -> Int -> Net -> Walk JStep (Either String Integer)
walkJump cfg fuel net = go fuel (target net (0, 0)) initialToken [root]
  where
    root = Record (0, 0) [] [] IM.empty 0
    go 0 _ _ _ = Halt (Left "out of fuel")
    go f (n, p) tok rs = case IM.lookup n (netNodes net) of
      Just KRoot -> case tok of
        Token [] [] s [A v] | all null (IM.elems s), null rs -> Halt (Right v)
        _ -> Halt (Left ("jump run ended with a malformed token: " ++ show tok))
      Just k -> case stepRule cfg k p tok of
        Left e -> Halt (Left e)
        Right (r, q, tok') ->
          let a = asks cfg k p (tokD tok)
              rs1 = case a of
                AskRecord port -> Record (n, port) (tokM tok) (tokI tok) (tokS tok) 0 : rs
                AskCount | r0 : rest <- rs -> r0 { recSucc = recSucc r0 + 1 } : rest
                _ -> rs
              pushed = case (a, rs1) of
                (AskRecord _, r0 : _) -> Just r0
                _ -> Nothing
              counted = case a of
                AskCount -> not (null rs)
                _ -> False
          in if not (produces cfg k p (tokD tok))
               then let to = target net (n, q)
                    in JStep n k p r q pushed counted Nothing to tok' rs1 :> go (f - 1) to tok' rs1
               else case (rs1, tokD tok') of
                 (rec : rest, A v : d') ->
                   let tokJ = Token (recM rec) (recI rec) (recS rec) (A (v + recSucc rec) : d')
                   in JStep n k p r q pushed counted (Just rec) (recResume rec) tokJ rest
                        :> go (f - 1) (recResume rec) tokJ rest
                 ([], _) -> Halt (Left ("jump: an answer with no record at " ++ show (n, p)))
                 _ -> Halt (Left "jump: no answer after an answer step")
      Nothing -> Halt (Left ("no node " ++ show n))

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

-- | What a step does with questions and answers, for traces: it asks a
-- question that the jump machine keeps a record for ('EvAsk'), produces an
-- answer ('EvAnswer'), or brings an answer back to where its question was
-- asked ('EvArrive'). Read from 'asks', 'produces' and 'arrives', the
-- functions the jump machine and 'answerJourneys' use.
data Event = EvAsk | EvAnswer | EvArrive
  deriving (Eq, Show)

stepEvents :: Config -> Kind -> Int -> [DElem] -> [Event]
stepEvents cfg k p d =
  [ EvAsk | AskRecord _ <- [asks cfg k p d] ] ++ [ EvAnswer | produces cfg k p d ]
  ++ [ EvArrive | arrives cfg k p d ]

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
