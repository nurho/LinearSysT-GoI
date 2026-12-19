-- | The leaping machine (Mackie 1995, §5; the 1994 thesis, §6.4.3): the
-- reversible machine with a return record for every question, so that an
-- answer leaps back to where its question was asked instead of travelling
-- back; and 'answerJourneys', which counts in a reversible run the steps
-- the leaps skip.
module Machine.Leap
  ( JStats (..)
  , Record (..)
  , JStep (..)
  , walkJump
  , runJump
  , Event (..)
  , stepEvents
  , answerJourneys
  ) where

import qualified Data.IntMap.Strict as IM

import Machine.Rules
import Machine.Run
import Net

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
    sample tok@(Token m _ _ d) nr st = st
      { jsMaxRecords = max (jsMaxRecords st) nr
      , jsMaxM = max (jsMaxM st) (length m)
      , jsMaxD = max (jsMaxD st) (length d)
      , jsPeakBits = max (jsPeakBits st) (tokenBits tok)
      }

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
answerJourneys cfg fuel net = go initialToken [Nothing] 0 0 0 (walk cfg fuel net initialToken)
  where
    -- tok: the token the next step arrives with; records: one per pending
    -- question, top first, Just the step its answer was produced at once
    -- it has one; steps: steps so far; nj, sj: outermost journeys so far,
    -- and the steps spent on them.
    go _ records steps nj sj (Halt (Right _)) = case records of
      [Just tp] -> Right (steps, nj + 1, sj + steps - tp)
      _ -> Left "answerJourneys: the root's record is not answered at the end"
    go _ _ _ _ _ (Halt (Left e)) = Left e
    go tok records steps nj sj (s :> rest) = do
      let (n, k, p, d) = (rsNode s, rsKind s, rsIn s, tokD tok)
      -- the arrival closes the top record's journey
      (records1, nj1, sj1) <- if arrives cfg k p d
        then case records of
          Just tp : outer
            | any isJust' outer -> Right (outer, nj, sj)            -- nested
            | otherwise         -> Right (outer, nj + 1, sj + steps - tp)
          _ -> Left ("answerJourneys: arrival without an answered record at " ++ show (n, p))
        else Right (records, nj, sj)
      let records2 = case asks cfg k p d of
            AskRecord _ -> Nothing : records1
            _ -> records1
          records3 | produces cfg k p d, _ : outer <- records2 = Just steps : outer
                   | otherwise = records2
      go (rsToken s) records3 (steps + 1) nj1 sj1 rest
    isJust' (Just _) = True
    isJust' Nothing = False
