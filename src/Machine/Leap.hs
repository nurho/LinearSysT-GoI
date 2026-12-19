-- | The leaping machine (Mackie 1995, §5, p. 207; the 1994 thesis, §6.4.3,
-- pp. 189–191; the 2017 paper only hints at it, p. 12): the reversible
-- machine with a return record for every question, so that an answer
-- leaps back to where its question was asked instead of travelling back;
-- and 'answerJourneys', which counts in a reversible run the steps the
-- leaps skip. Background and measurements: docs/jump.md.
--
-- Words: a jump is any move of the token along an edge; a leap is the
-- shortcut from an answer to its question, and counts as one jump. The
-- code says "jump" where the command line does (@--jump@, 'runJump',
-- "jump run" in error messages).
--
-- Where it sits: it uses "Machine.Rules"'s 'stepRule' unchanged, and adds
-- the records around it. "CGen" writes the same machine as C with
-- @-DJUMP@ (persistent stacks, so a record is a few pointers: see
-- "CGen.Runtime"). @linsyst run --jump@ checks its answer against the
-- reference evaluator ("Eval"), and its jump count against the reversible
-- run's answer journeys; it prints a leap as an "answer jump".
--
-- = Records
--
-- Mackie keeps a question stack @qs ::= (M, E, l) : qs@ (1995, p. 207).
-- Here a 'Record' holds the port where the answer will arrive and m, i, s
-- as they were when the question was asked. Records are pushed
--
-- * at the root, before the run starts;
-- * at I, when it asks the count term (i₁): the answer resumes at I's
--   port 0;
-- * at S, when it asks its argument (s₁): the answer resumes at S's port
--   1. With the shared question (@--share@) S asks nothing new: it adds 1
--   to the top record's 'recSucc' instead, and the answer is raised by
--   that much when it leaps.
--
-- A record is popped when an answer is produced: at a number node (rule n)
-- and, without @--share@, at S (rule s₂: S's result k+1 is the answer to
-- the question asked of S). The token then leaps to the record's port with the
-- answer, and m, i, s restored from the record.
--
-- Why this is right: the answer would go back along the question's path in
-- reverse, and that path contains no I and (without @--share@) no S going
-- the other way, since each of those pushes its own record. The nodes left
-- (multiplexers, counters, t nodes) undo on the way back what they did on
-- the way out, so the token would arrive with the m, i and s it had when
-- the question was asked. They never touch d, so d is not saved: the
-- answer on top of d is the one produced (plus 'recSucc' with @--share@),
-- and what is below it is unchanged.
--
-- The leaping machine is not reversible: the leap forgets the path.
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

-- The leap ----------------------------------------------------------------

-- | A return record of the leaping machine: where the answer goes back to,
-- the token's m, i and s as they were when the question was asked, and
-- (with the shared question at S) the number of S nodes the question has
-- passed since, which the answer must be increased by.
data Record = Record
  { recResume :: Port               -- ^ the port the answer arrives at
  , recM      :: [Dir]              -- ^ m when the question was asked
  , recI      :: [IElem]            -- ^ i when the question was asked
  , recS      :: IM.IntMap [IElem]  -- ^ s when the question was asked
  , recSucc   :: !Integer           -- ^ S nodes passed since (--share)
  }

-- | Statistics of a run of the leaping machine, as @linsyst run --jump@
-- prints them.
data JStats = JStats
  { jsJumps      :: !Int  -- ^ jumps, counting each leap as one
  , jsJourneys   :: !Int  -- ^ leaps taken
  , jsMaxRecords :: !Int  -- ^ peak depth of the record stack
  , jsMaxM       :: !Int  -- ^ maximum height of m
  , jsMaxD       :: !Int  -- ^ maximum height of d
  , jsPeakBits   :: !Int  -- ^ peak of the live token (as 'stPeakBits'),
                          --   not counting the records
  } deriving (Eq, Show)

-- | Run the leaping machine (Mackie 1995, Section 5; thesis Section 6.4.3;
-- the records are described in the module header). A question pushes a
-- return record: at the root, at I when it asks for the count (i₁), and
-- at S when it asks for its argument (s₁; with the shared question S asks
-- nothing, and instead counts itself in the top record). When an answer is
-- produced (a number node answering a question, or S's s₂), the top record
-- is popped, m, i and s are restored from it, and the token leaps to the
-- record's port with the answer instead of travelling back. The path back
-- is the reverse of a well-balanced path, so the token would have arrived
-- there with the same m, i and s and the same d. The leap is one jump. The
-- run is not reversible. It is a fold over 'walkJump'.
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

-- | One step of the leaping machine. As 'RStep', plus what the step did to
-- the records: a question pushed a record ('jtPushed'); with the shared
-- question, S counted itself in the top record ('jtCounted'); an answer
-- popped a record ('jtJumped') and the token leapt to the record's port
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

-- | The leaping machine, step by step (see 'runJump', which folds over it).
-- At the end the record stack must be empty (the root's record was the
-- last one popped) and the token must be (ε, ε, ε, n).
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

-- | What a step does about questions: push a record whose answer resumes
-- at the given port of this node, count itself in the top record (S with
-- the shared question), or nothing.
data Ask = AskRecord Int | AskCount | NoAsk

-- | Does a step ask a question? With a record whose answer returns to the
-- given port of the same node (I: its count port; S: its argument port),
-- or, for S with the shared question, by counting itself in the top record.
asks :: Config -> Kind -> Int -> [DElem] -> Ask
asks cfg k p d = case (k, p, d) of
  (KIterI, 1, _)    -> AskRecord 0
  (KSucc, 0, Q : _) -> if cfgShare cfg then AskCount else AskRecord 1
  _                 -> NoAsk

-- | Does a step produce an answer (on the token it arrives with)? If so,
-- the leaping machine leaps after it.
produces :: Config -> Kind -> Int -> [DElem] -> Bool
produces cfg k p d = case (k, p, d) of
  (KNum _, 0, Q : _)      -> True
  (KSucc, 1, A _ : Q : _) -> not (cfgShare cfg)
  _                       -> False

-- | Is a step the arrival of an answer at the port its question was asked
-- from (where the leaping machine resumes)?
arrives :: Config -> Kind -> Int -> [DElem] -> Bool
arrives cfg k p d = case (k, p, d) of
  (KIterI, 0, A _ : _)    -> True
  (KSucc, 1, A _ : Q : _) -> not (cfgShare cfg)
  _                       -> False

-- | What a step does with questions and answers, for traces: it asks a
-- question that the leaping machine keeps a record for ('EvAsk'), produces
-- an answer ('EvAnswer'), or brings an answer back to where its question
-- was asked ('EvArrive'). Read from 'asks', 'produces' and 'arrives', the
-- functions the leaping machine and 'answerJourneys' use.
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
-- inside the outer journey, which the leaping machine skips as a whole. So
-- only outermost journeys count. Returns (steps, journeys, steps spent on
-- journeys), where the steps of a journey are the edges the answer
-- travels: from the step that produced it up to its arrival. The leaping
-- machine takes @steps - journey steps + journeys@ jumps, with one leap per
-- journey (test/Spec.hs checks this against 'runJump').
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
