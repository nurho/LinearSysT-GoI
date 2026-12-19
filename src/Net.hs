-- | Networks, and the translation T(·) of terms into networks (Mackie
-- 2017, §3, pp. 7–9; the recursor's figure is on p. 8, the example
-- networks on p. 9 and in Fig. 2, p. 10; the known base value of §5,
-- p. 11).
--
-- Where it sits: "Check" has accepted the term; 'compileOpts' turns it
-- into a 'Net', a fixed graph of nodes joined by edges between ports.
-- "Machine" moves a token over this graph, and "CGen" turns each
-- (node, port) of it into a block of C. The network never changes while
-- the program runs: all the run-time state is in the token.
--
-- Main definitions: 'Kind' (the node kinds), 'Port' (node, port number),
-- 'Net' (nodes and a symmetric wire map), 'target' (the port at the
-- other end of an edge), 'Options' and 'Placement' (the choices below),
-- 'compileOpts' (the translation) and 'compileInfo' (the same, also
-- recording which subterm each node came from).
--
-- = Ports
--
-- Port 0 is always the principal port •. Node 0 is always the root.
--
-- * 'KRoot'  : 0 = the root edge of the whole program.
-- * 'KNum' n : 0.
-- * 'KSucc'  : 0 = result (towards the parent), 1 = argument.
-- * 'KMux'   : 0 = principal, 1 = left (l), 2 = right (r). One kind of
--   multiplexer serves four constructs:
--
--     - λx.t       : 0 = parent,      1 = body t,     2 = the occurrence of x
--     - t u        : 0 = function t,  1 = parent,     2 = argument u
--     - ⟨t, u⟩     : 0 = parent,      1 = t,          2 = u
--     - let ⟨x,y⟩ = t in u : the root is u's root; 0 = t, 1 = x, 2 = y
--
-- * The iterator @iter n f b@ uses five kinds of node (p. 8):
--
--     - 'KIterI' (I)  : 0 = the count term n (principal), 1 = parent, 2 = counter c
--     - 'KCnt'   (c)  : 0 = to c′, 1 = to I, 2 = the argument of the step
--     - 'KCnt''  (c′) : 0 = to c,  1 = the result of the step, 2 = the base b
--     - a 'KMux' applying the step function: 0 = f, 1 = c′, 2 = c
--     - t nodes ('KTag' j, or 'KTagK' j n with known base), where the
--       token leaves the iterator's scope: port 1 faces the iterator, port 0
--       faces the outside. Arriving at port 1 the token is leaving, and the
--       t node saves the iterator's state (the top of i) in its stack s[j];
--       coming back in at port 0 it restores it.
--
-- = Where the t nodes go ('Placement')
--
-- The paper's figure of the recursor (p. 8) puts a t node on the root edge
-- of the step function and one on the root edge of the base; its example
-- networks (p. 9, Fig. 2) leave them out where the step or base is closed.
--
-- * 'TPaper' (the default; @--tpaper@): a t node on the root edge of the
--   step (between the application node and f) and on the root edge of the
--   base (between c′ and b), but none on a closed step or base. A closed
--   term never leaves the iterator's scope from inside, so its t node
--   would only save the state on the way in and restore it on the way out.
--   The paper says networks can be simplified at compile time (p. 9); the
--   1994 thesis (§6.4.2, pp. 187–188) leaves out a t node whose saved
--   environment is empty (docs/faithfulness.md, §4.1).
-- * 'TRoot' (@--troot@): a t node on every root edge, closed or not. It
--   gives the same results with about 20% more jumps.
-- * 'TFree' (@--tfree@; the default before December 2026): a t node on
--   each free-variable edge of f and of b, the other place a token can
--   leave the scope. For Ackermann and the Church towers it builds the
--   same network as 'TPaper'.
--
-- = One stack per t node, or per iterator ('optPerIterator')
--
-- The paper indexes s by iterator: all the t nodes of one iterator share a
-- stack. Here each t node has its own stack by default. With a shared
-- stack, a token can leave through the base's t node (saving the state
-- there), come back in through the step's t node, and restore the state
-- the step's node saved instead of its own: @two two (λy.S y) 0@ gets
-- stuck. @--per-iterator@ gives the paper's sharing (README, decision 3).
--
-- = Known base ('optKnownBase', §5, p. 11; on by default, @--no-known-base@)
--
-- Inside the base the top of i is always the bare count n (c′'s z′* has
-- turned the pair (n, 0) into n), so a t node on the base side would save
-- the same value every time. When the count is a literal n, that t node
-- is a 'KTagK' j n instead: leaving, it drops n from i and saves nothing;
-- coming back, it pushes n again. The jumps are the same; the s stacks
-- stay small. With known base, one stack per iterator works on
-- @two two@, but still gets stuck when a count is computed.
module Net
  ( Kind (..)
  , Port
  , Net (..)
  , Placement (..)
  , Options (..)
  , defaultOptions
  , compile
  , compileOpts
  , NodeInfo (..)
  , compileInfo
  , target
  , prettyNet
  ) where

import Control.Monad.State.Strict
import qualified Data.IntMap.Strict as IM
import qualified Data.Map.Strict as M
import qualified Data.Set as S

import Syntax

-- | The kinds of node (Mackie 2017, pp. 5–7). The names are printed by
-- @linsyst net@ and @linsyst trace@, so they stay as they are.
data Kind
  = KRoot               -- ^ the root: where the first question starts and the answer ends
  | KNum Integer        -- ^ a numeral n (p. 5)
  | KSucc               -- ^ the successor S (p. 6)
  | KMux                -- ^ a multiplexer m: λ, application, pair or let (p. 6)
  | KIterI              -- ^ the iterator node I (p. 6)
  | KCnt                -- ^ the counter c (p. 7)
  | KCnt'               -- ^ the counter c′ (p. 7)
  | KTag Int            -- ^ a t node t_j, saving to stack j of s (p. 7)
  | KTagK Int Integer   -- ^ a t node on the base side of an iterator whose
                        --   count is the literal n (known base, §5)
  deriving (Eq, Show)

-- | (node id, port number)
type Port = (Int, Int)

-- | A network. Edges join ports; 'target' follows one.
data Net = Net
  { netNodes :: IM.IntMap Kind
  , netWires :: M.Map Port Port   -- ^ symmetric: each edge stored both ways
  , netIters :: Int               -- ^ number of iterators
  , netTags  :: Int               -- ^ number of s stacks: one per t node, or one
                                  --   per iterator (--per-iterator)
  } deriving (Show)

-- | The port at the other end of the edge.
target :: Net -> Port -> Port
target net p = case M.lookup p (netWires net) of
  Just q  -> q
  Nothing -> error ("Net.target: dangling port " ++ show p)

-- | Where a node came from: for drawing the network and linking its nodes
-- to the source ('compileInfo'). The network itself does not need it.
data NodeInfo = NodeInfo
  { niPath :: Path          -- ^ the subterm the node was made for (see "Syntax")
  , niTerm :: String        -- ^ what made it: root, num, succ, lam, app, pair,
                            --   let, iter (I, c and c′), apply (the
                            --   iterator's step application) or tag
  , niIter :: Maybe Int     -- ^ the iterator it belongs to (I, c, c′, apply, t)
  , niSide :: Maybe String  -- ^ t nodes: on the "step" or the "base" side
  , niVar  :: Maybe Name    -- ^ t nodes on a free-variable edge: the variable
  } deriving (Eq, Show)

-- | The state of the compilation: the next node number, the network so
-- far, and where each node came from.
data BuildState = BuildState { bsNext :: !Int, bsNet :: !Net, bsInfo :: !(IM.IntMap NodeInfo) }

type Build = State BuildState

node :: NodeInfo -> Kind -> Build Int
node info k = do
  b <- get
  let n = bsNext b
  put b { bsNext = n + 1
        , bsNet = (bsNet b) { netNodes = IM.insert n k (netNodes (bsNet b)) }
        , bsInfo = IM.insert n info (bsInfo b) }
  pure n

-- | Information for a node made for the subterm at a path.
at :: Path -> String -> NodeInfo
at path what = NodeInfo path what Nothing Nothing Nothing

connect :: Port -> Port -> Build ()
connect p q = modify $ \b ->
  let net = bsNet b
      ws  = netWires net
  in if M.member p ws || M.member q ws
       then error ("Net.connect: port already used " ++ show (p, q))
       else b { bsNet = net { netWires = M.insert p q (M.insert q p ws) } }

freshIter :: Build Int
freshIter = do
  b <- get
  let j = netIters (bsNet b)
  put b { bsNet = (bsNet b) { netIters = j + 1 } }
  pure j

freshTag :: Build Int
freshTag = do
  b <- get
  let j = netTags (bsNet b)
  put b { bsNet = (bsNet b) { netTags = j + 1 } }
  pure j

-- | Where the t nodes go (see the module header).
data Placement
  = TPaper  -- ^ root edges, none on a closed step or base (the default)
  | TRoot   -- ^ every root edge
  | TFree   -- ^ every free-variable edge
  deriving (Eq, Show)

data Options = Options
  { optPlacement   :: Placement
  , optPerIterator :: Bool   -- ^ all t nodes of an iterator share one stack
  , optKnownBase   :: Bool   -- ^ Section 5: don't save a known base count
  } deriving (Eq, Show)

-- | The configuration closest to the paper that is correct: root
-- placement without t nodes on closed terms, one stack per t node, and the
-- paper's Section 5 known-base optimisation (the default since December
-- 2026; before, it was off).
defaultOptions :: Options
defaultOptions = Options TPaper False True

-- | Compile a closed, linear term (check it with "Check" first).
compile :: Term -> Net
compile = compileOpts defaultOptions

compileOpts :: Options -> Term -> Net
compileOpts o t = fst (compileInfo o t)

-- | 'compileOpts', also saying where each node came from.
compileInfo :: Options -> Term -> (Net, IM.IntMap NodeInfo)
compileInfo o t = (bsNet b, bsInfo b)
  where
    b = execState (build o [] t (0, 0) M.empty) start
    start = BuildState 1 (Net (IM.singleton 0 KRoot) M.empty 0 0) (IM.singleton 0 (at [] "root"))

-- | @build o path t parent env@ builds T(t), connecting its root to @parent@
-- and each free variable x to the port @env ! x@. @path@ is t's position in
-- the whole program, recorded with each node. One case per construct of
-- the translation (p. 8). A variable is just a wire: linearity means each
-- binder's port is used by exactly one occurrence.
build :: Options -> Path -> Term -> Port -> M.Map Name Port -> Build ()
build o path t parent env = case t of
  Var x -> case M.lookup x env of
    Just p  -> connect parent p
    Nothing -> error ("Net.build: unbound variable " ++ x)
  Num n -> do
    k <- node (at path "num") (KNum n)
    connect (k, 0) parent
  Succ a -> do
    k <- node (at path "succ") KSucc
    connect (k, 0) parent
    build o (path ++ [0]) a (k, 1) env
  Lam x b -> do
    m <- node (at path "lam") KMux
    connect (m, 0) parent
    build o (path ++ [0]) b (m, 1) (M.insert x (m, 2) env)
  App f a -> do
    m <- node (at path "app") KMux
    connect (m, 1) parent
    build o (path ++ [0]) f (m, 0) env
    build o (path ++ [1]) a (m, 2) env
  Pair a b -> do
    m <- node (at path "pair") KMux
    connect (m, 0) parent
    build o (path ++ [0]) a (m, 1) env
    build o (path ++ [1]) b (m, 2) env
  -- let ⟨x, y⟩ = t in u: u's root is the whole term's root; the
  -- multiplexer's principal port faces t, and x and y are its two sides.
  Let x y a b -> do
    m <- node (at path "let") KMux
    build o (path ++ [1]) b parent (M.insert x (m, 1) (M.insert y (m, 2) env))
    build o (path ++ [0]) a (m, 0) env
  -- iter n f b (the figure on p. 8): I asks the count term n for the
  -- count; c and c′ keep the pair (c₁, c₂) on i that says which
  -- application of f the token is in; the multiplexer ap applies f; t
  -- nodes go where the placement says.
  Iter n f b -> do
    it <- freshIter
    let mine what = (at path what) { niIter = Just it }
        tagInfo side var = NodeInfo (path ++ [if side == "step" then 1 else 2]) "tag" (Just it) (Just side) var
    i  <- node (mine "iter") KIterI
    c  <- node (mine "iter") KCnt
    c' <- node (mine "iter") KCnt'
    ap <- node (mine "apply") KMux
    connect (i, 1) parent
    build o (path ++ [0]) n (i, 0) env
    connect (i, 2) (c, 1)
    connect (c, 0) (c', 0)
    connect (c, 2) (ap, 2)
    connect (c', 1) (ap, 1)
    -- idx: the stack the t nodes share, with --per-iterator; known: the
    -- literal count, with known base (only the base side uses it)
    let idx = if optPerIterator o then Just it else Nothing
        known = case n of
          Num k | optKnownBase o -> Just k
          _ -> Nothing
        open u = not (S.null (freeVars u))
    case optPlacement o of
      TFree -> do
        envF <- tagged (tagInfo "step" . Just) idx Nothing (freeVars f) env
        build o (path ++ [1]) f (ap, 0) envF
        envB <- tagged (tagInfo "base" . Just) idx known (freeVars b) env
        build o (path ++ [2]) b (c', 2) envB
      _ -> do
        let always = optPlacement o == TRoot
        if always || open f
          then do tf <- rootTag (tagInfo "step" Nothing) idx Nothing (ap, 0); build o (path ++ [1]) f (tf, 0) env
          else build o (path ++ [1]) f (ap, 0) env
        if always || open b
          then do tb <- rootTag (tagInfo "base" Nothing) idx known (c', 2); build o (path ++ [2]) b (tb, 0) env
          else build o (path ++ [2]) b (c', 2) env

-- | Put a t node on the edge of each free variable leaving an iterator.
-- Each t node gets its own index, i.e. its own stack in the s array, unless
-- an iterator index is given (one stack per iterator). With a known base
-- count k the node is a 'KTagK'.
tagged :: (Name -> NodeInfo) -> Maybe Int -> Maybe Integer -> S.Set Name -> M.Map Name Port -> Build (M.Map Name Port)
tagged info idx known vars env = foldM step env (S.toList vars)
  where
    step e x = case M.lookup x e of
      Nothing -> error ("Net.tagged: unbound variable " ++ x)
      Just p  -> do
        k <- tagNode (info x) idx known
        connect (k, 0) p
        pure (M.insert x (k, 1) e)

-- | A t node whose port 1 is wired to the iterator's port p; the term goes
-- on its port 0 (returned).
rootTag :: NodeInfo -> Maybe Int -> Maybe Integer -> Port -> Build Int
rootTag info idx known p = do
  k <- tagNode info idx known
  connect (k, 1) p
  pure k

-- | A new t node: its stack is the iterator's (if given) or a fresh one.
-- With one stack per iterator, s has one stack per iterator, so the
-- indices are the iterator numbers and netTags is raised to cover them.
tagNode :: NodeInfo -> Maybe Int -> Maybe Integer -> Build Int
tagNode info idx known = do
  j <- case idx of
    Nothing -> freshTag
    Just it -> do
      modify $ \b -> b { bsNet = (bsNet b) { netTags = max (netTags (bsNet b)) (it + 1) } }
      pure it
  node info (maybe (KTag j) (KTagK j) known)

prettyNet :: Net -> String
prettyNet net = unlines $
  [ show n ++ ": " ++ show k ++ "  " ++ unwords [ show p ++ "->" ++ show (target net (n, p)) | p <- ports k ]
  | (n, k) <- IM.toList (netNodes net) ]
  where
    ports k = case k of
      KRoot  -> [0]
      KNum _ -> [0]
      KSucc  -> [0, 1]
      KTag _ -> [0, 1]
      KTagK _ _ -> [0, 1]
      _      -> [0, 1, 2]
