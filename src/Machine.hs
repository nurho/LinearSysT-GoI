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
module Machine
  ( DElem (..)
  , IElem (..)
  , Dir (..)
  , Token (..)
  , Stats (..)
  , initialToken
  , run
  , runBackward
  , runNat
  , traceRun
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
  } deriving (Eq, Show)

initialToken :: Token
initialToken = Token [] [] IM.empty [Q]

-- | One step: the token arrives at a port of a node; return the port it
-- leaves from and the new token.
step :: Kind -> Int -> Token -> Either String (Int, Token)
step kind port tok@(Token m i s d) = case (kind, port) of
  -- Value node n: collect n on a question, drop it off on an answer.
  (KNum n, 0) -> case d of
    Q : d'            -> ok 0 tok { tokD = A n : d' }
    A k : d' | k == n -> ok 0 tok { tokD = Q : d' }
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

  _ -> bad
  where
    ok p t = Right (p, t)
    bad = Left ("stuck at " ++ show kind ++ " port " ++ show port ++ " with " ++ show tok)

measure :: Token -> Stats -> Stats
measure (Token m i s d) (Stats j mm mi md piw psw pb) =
  Stats (j + 1) (max mm lm) (max mi (length i + sum (map length ss))) (max md ld)
        (max piw iw) (max psw sw) (max pb (lm + 64 * (iw + sw + ld)))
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
runFrom :: Int -> Net -> Token -> Either String (Token, Stats)
runFrom fuel net tok0 = go fuel (target net (0, 0)) tok0 (measure tok0 (Stats (-1) 0 0 0 0 0 0))
  where
    go 0 _ _ _ = Left "out of fuel"
    go f (n, p) tok st = case IM.lookup n (netNodes net) of
      Just KRoot -> Right (tok, st)
      Just k -> do
        (q, tok') <- step k p tok
        go (f - 1) (target net (n, q)) tok' (measure tok' st)
      Nothing -> Left ("no node " ++ show n)

-- | Run a program forwards, starting from (ε, ε, ε, ∗ : ε).
run :: Int -> Net -> Either String (Token, Stats)
run fuel net = runFrom fuel net initialToken

-- | Run backwards: start from the answer (ε, ε, ε, n : ε); a correct
-- reversible run must end at the initial question (ε, ε, ε, ∗ : ε).
runBackward :: Int -> Net -> Integer -> Either String (Token, Stats)
runBackward fuel net n = runFrom fuel net initialToken { tokD = [A n] }

-- | Run forwards and check that the final token is (ε, ε, ε, n : ε).
runNat :: Int -> Net -> Either String (Integer, Stats)
runNat fuel net = do
  (tok, st) <- run fuel net
  case tok of
    Token [] [] s [A n] | all null (IM.elems s) -> Right (n, st)
    _ -> Left ("run ended with a malformed token: " ++ show tok)

-- | The sequence of (arrival port, token) pairs, for comparing with the
-- traces printed in the paper. The last entry is the arrival at the root.
traceRun :: Int -> Net -> [(Port, Kind, Token)]
traceRun fuel net = go fuel (target net (0, 0)) initialToken
  where
    go 0 _ _ = []
    go f (n, p) tok = case IM.lookup n (netNodes net) of
      Just KRoot -> [((n, p), KRoot, tok)]
      Just k -> ((n, p), k, tok) : case step k p tok of
        Right (q, tok') -> go (f - 1) (target net (n, q)) tok'
        Left _ -> []
      Nothing -> []
