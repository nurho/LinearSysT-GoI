-- | Running the reversible machine (Mackie 2017, §3–4): the run as a
-- stream of steps ('walk'), and what is read from it: forward and backward
-- runs with their statistics, and traces.
module Machine.Run
  ( Stats (..)
  , measure
  , RStep (..)
  , Walk (..)
  , walk
  , runWith
  , runBackwardWith
  , runNat
  , runNatWith
  , traceRun
  , traceRunWith
  , traceWalk
  ) where

import qualified Data.IntMap.Strict as IM

import Machine.Rules
import Net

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

-- | No run yet: every count and peak is zero.
noStats :: Stats
noStats = Stats 0 0 0 0 0 0 0 0

-- | Count one jump, and raise the peaks to cover the token it arrives with.
measure :: Token -> Stats -> Stats
measure tok st = peaks tok st { stJumps = stJumps st + 1 }

-- | Raise the peaks to cover a token; the jump count is unchanged.
peaks :: Token -> Stats -> Stats
peaks tok@(Token _ i s _) (Stats j mm mi md piw psw pb ms) =
  Stats j (max mm (szMBits sz)) (max mi (length i + sum (map length ss))) (max md (szDWords sz))
        (max piw (szIWords sz)) (max psw (szSWords sz)) (max pb (sizeBits sz))
        (maximum (ms : map length ss))
  where
    sz = tokenSize tok
    ss = IM.elems s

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
-- 'runFrom' (so 'runWith', 'runBackwardWith' and 'runNatWith') is a fold
-- over it, and 'traceRunWith' and "Machine.Leap"'s 'answerJourneys' read
-- it too.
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
runFrom cfg fuel net tok0 = go (peaks tok0 noStats) (walk cfg fuel net tok0)
  where
    go !st (s :> rest) = go (measure (rsToken s) st) rest
    go st (Halt r) = fmap (\t -> (t, st)) r

-- | Run a program forwards, starting from (ε, ε, ε, ∗ : ε).
runWith :: Config -> Int -> Net -> Either String (Token, Stats)
runWith cfg fuel net = runFrom cfg fuel net initialToken

-- | Run backwards: start from the answer (ε, ε, ε, n : ε); a correct
-- reversible run must end at the initial question (ε, ε, ε, ∗ : ε).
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
traceRunWith cfg fuel net = arrivalsOf (traceWalk cfg fuel net)
  where
    arrivalsOf (a :> rest) = a : arrivalsOf rest
    arrivalsOf (Halt _) = []

-- | The trace as a stream of arrivals, ending with why it ended: 'Nothing'
-- when the token reached the root, or what stopped it (stuck, out of fuel).
traceWalk :: Config -> Int -> Net -> Walk (Port, Kind, Token) (Maybe String)
traceWalk cfg fuel net = arrivals fuel (target net (0, 0)) initialToken (walk cfg fuel net initialToken)
  where
    -- Each arrival is the port a step of the walk arrives at, with the
    -- token it carries. The trace ends with the arrival at the root, or,
    -- if the token gets stuck, with the arrival where it got stuck; out of
    -- fuel, it ends before the arrival the fuel did not reach.
    arrivals 0 _ _ _ = Halt (Just "out of fuel")
    arrivals f (n, p) tok w = case IM.lookup n (netNodes net) of
      Just KRoot -> ((n, p), KRoot, tok) :> Halt Nothing
      Just k -> ((n, p), k, tok) :> case w of
        s :> rest -> arrivals (f - 1) (rsTo s) (rsToken s) rest
        Halt r -> Halt (Just (either id (const "the walk ended early") r))
      Nothing -> Halt (Just ("no node " ++ show n))
