-- | Networks and the compilation T(·) of terms into networks (Mackie 2017,
-- Section 3).
--
-- Port conventions (port 0 is always the principal port •):
--
-- * 'KRoot'  : 0 = the root edge of the whole program.
-- * 'KNum' n : 0.
-- * 'KSucc'  : 0 = result (towards the parent), 1 = argument.
-- * 'KMux'   : 0 = principal, 1 = left (l), 2 = right (r).
--
--     - λx.t       : 0 = parent,      1 = body t,     2 = the occurrence of x
--     - t u        : 0 = function t,  1 = parent,     2 = argument u
--     - ⟨t, u⟩     : 0 = parent,      1 = t,          2 = u
--     - let ⟨x,y⟩ = t in u : the root is u's root; 0 = t, 1 = x, 2 = y
--
-- * Iterator @iter n f b@ uses five kinds of node:
--
--     - 'KIterI' : 0 = the count term n (principal), 1 = parent, 2 = counter c
--     - 'KCnt'   (c)  : 0 = K (to c′), 1 = A (to I), 2 = S (argument of the step)
--     - 'KCnt''  (c′) : 0 = K (to c),  1 = R (result of the step), 2 = B (base b)
--     - a 'KMux' applying the step function: 0 = f, 1 = c′.R, 2 = c.S
--     - 'KTag' j on every free-variable edge of f and of b: 0 = outside the
--       iterator, 1 = inside. These record the iterator's state when the
--       token leaves the iterator's scope (Mackie's t nodes). Each t node
--       has its own index j and so its own stack s[j]: if all the t nodes of
--       one iterator shared a stack, a token leaving through the base and
--       coming back through the step function would restore the wrong
--       state (found with @two two (λy.S y) 0@).
--
--       'compileWith' 'TRoot' instead puts one t node on the root edge of
--       the step function (between the application node and f) and one on
--       the root edge of the base (between c′ and b), the other reading of
--       the paper's diagram (README, decision 2). Port 1 still faces the
--       iterator's own nodes and port 0 the term, so the token saves the
--       iterator's state when it enters f or b and restores it when it
--       comes back. 'compile' is 'compileWith' 'TFree'.
module Net
  ( Kind (..)
  , Port
  , Net (..)
  , Placement (..)
  , compile
  , compileWith
  , target
  , prettyNet
  ) where

import Control.Monad.State.Strict
import qualified Data.IntMap.Strict as IM
import qualified Data.Map.Strict as M
import qualified Data.Set as S

import Syntax

data Kind
  = KRoot
  | KNum Integer
  | KSucc
  | KMux
  | KIterI
  | KCnt
  | KCnt'
  | KTag Int
  deriving (Eq, Show)

-- | (node id, port number)
type Port = (Int, Int)

data Net = Net
  { netNodes :: IM.IntMap Kind
  , netWires :: M.Map Port Port   -- ^ symmetric: each edge stored both ways
  , netIters :: Int               -- ^ number of iterators
  , netTags  :: Int               -- ^ number of t nodes (size of the s array)
  } deriving (Show)

-- | The port at the other end of the edge.
target :: Net -> Port -> Port
target net p = case M.lookup p (netWires net) of
  Just q  -> q
  Nothing -> error ("Net.target: dangling port " ++ show p)

data B = B { bNext :: !Int, bNet :: !Net }

type Build = State B

node :: Kind -> Build Int
node k = do
  b <- get
  let n = bNext b
  put b { bNext = n + 1
        , bNet = (bNet b) { netNodes = IM.insert n k (netNodes (bNet b)) } }
  pure n

connect :: Port -> Port -> Build ()
connect p q = modify $ \b ->
  let net = bNet b
      ws  = netWires net
  in if M.member p ws || M.member q ws
       then error ("Net.connect: port already used " ++ show (p, q))
       else b { bNet = net { netWires = M.insert p q (M.insert q p ws) } }

freshIter :: Build Int
freshIter = do
  b <- get
  let j = netIters (bNet b)
  put b { bNet = (bNet b) { netIters = j + 1 } }
  pure j

freshTag :: Build Int
freshTag = do
  b <- get
  let j = netTags (bNet b)
  put b { bNet = (bNet b) { netTags = j + 1 } }
  pure j

-- | Where the t nodes go: on the free-variable edges of the step function
-- and the base (the default), or on their root edges.
data Placement = TFree | TRoot
  deriving (Eq, Show)

-- | Compile a closed, linear term (check it with "Check" first).
compile :: Term -> Net
compile = compileWith TFree

compileWith :: Placement -> Term -> Net
compileWith pl t = bNet (execState (build pl t (0, 0) M.empty) start)
  where
    start = B 1 (Net (IM.singleton 0 KRoot) M.empty 0 0)

-- | @build pl t parent env@ builds T(t), connecting its root to @parent@ and
-- each free variable x to the port @env ! x@.
build :: Placement -> Term -> Port -> M.Map Name Port -> Build ()
build pl t parent env = case t of
  Var x -> case M.lookup x env of
    Just p  -> connect parent p
    Nothing -> error ("Net.build: unbound variable " ++ x)
  Num n -> do
    k <- node (KNum n)
    connect (k, 0) parent
  Succ a -> do
    k <- node KSucc
    connect (k, 0) parent
    build pl a (k, 1) env
  Lam x b -> do
    m <- node KMux
    connect (m, 0) parent
    build pl b (m, 1) (M.insert x (m, 2) env)
  App f a -> do
    m <- node KMux
    connect (m, 1) parent
    build pl f (m, 0) env
    build pl a (m, 2) env
  Pair a b -> do
    m <- node KMux
    connect (m, 0) parent
    build pl a (m, 1) env
    build pl b (m, 2) env
  Let x y a b -> do
    m <- node KMux
    build pl b parent (M.insert x (m, 1) (M.insert y (m, 2) env))
    build pl a (m, 0) env
  Iter n f b -> do
    _  <- freshIter
    i  <- node KIterI
    c  <- node KCnt
    c' <- node KCnt'
    ap <- node KMux
    connect (i, 1) parent
    build pl n (i, 0) env
    connect (i, 2) (c, 1)
    connect (c, 0) (c', 0)
    connect (c, 2) (ap, 2)
    connect (c', 1) (ap, 1)
    case pl of
      TFree -> do
        envF <- tagged (freeVars f) env
        build pl f (ap, 0) envF
        envB <- tagged (freeVars b) env
        build pl b (c', 2) envB
      TRoot -> do
        tf <- rootTag (ap, 0)
        build pl f (tf, 0) env
        tb <- rootTag (c', 2)
        build pl b (tb, 0) env

-- | Put a t node on the edge of each free variable leaving an iterator.
-- Each t node gets its own index, i.e. its own stack in the s array.
tagged :: S.Set Name -> M.Map Name Port -> Build (M.Map Name Port)
tagged vars env = foldM step env (S.toList vars)
  where
    step e x = case M.lookup x e of
      Nothing -> error ("Net.tagged: unbound variable " ++ x)
      Just p  -> do
        j <- freshTag
        k <- node (KTag j)
        connect (k, 0) p
        pure (M.insert x (k, 1) e)

-- | A t node whose port 1 is wired to the iterator's port p; the term goes
-- on its port 0 (returned).
rootTag :: Port -> Build Int
rootTag p = do
  j <- freshTag
  k <- node (KTag j)
  connect (k, 1) p
  pure k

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
      _      -> [0, 1, 2]
