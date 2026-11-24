-- | Tests:
--
-- 1. The two token traces printed in Mackie (2017), Section 3, step by step.
-- 2. Example programs and the results quoted in the paper.
-- 3. Programs the type system must reject.
-- 4. QuickCheck on random closed, linear, well-typed programs of type N:
--    the token machine agrees with the reference evaluator, and running it
--    backwards from the answer returns to the initial question.
module Main (main) where

import Control.Monad.State.Strict
import Data.IORef
import qualified Data.IntMap.Strict as IM
import System.Exit (exitFailure)
import Test.QuickCheck

import Check
import Eval
import Machine
import Net
import Parser
import Syntax

-- Small test framework ----------------------------------------------------------

type Failures = IORef Int

expect :: Failures -> String -> Bool -> IO ()
expect ref name ok = do
  putStrLn ((if ok then "  pass  " else "  FAIL  ") ++ name)
  unless ok (modifyIORef' ref (+ 1))

prog :: String -> Term
prog src = either error id (parseProgram "<test>" src)

defs :: String
defs = unlines
  [ "add  = \\m n. iter m (\\x. S x) n;"
  , "mult = \\m n. iter m (add n) 0;"
  , "two  = \\f x. iter 2 f x;"
  , "ack  = \\m n. (iter m (\\g u. iter (S u) g 1) (\\x. S x)) n;"
  ]

fuel :: Int
fuel = 50000000

-- 1. Paper traces ---------------------------------------------------------------

-- (λx.Sx) 3: the paper lists the token on edges a b c d b e e b d c b a.
trace1 :: [([Dir], [DElem])]
trace1 =
  [ ([], [Q]), ([L], [Q]), ([], [Q]), ([], [Q, Q]), ([R], [Q, Q]), ([], [Q, Q])
  , ([], [A 3, Q]), ([R], [A 3, Q]), ([], [A 3, Q]), ([], [A 4]), ([L], [A 4]), ([], [A 4]) ]

-- iter 2 (λx.Sx) 3. The paper's network is β-reduced, ours keeps the λ and
-- the application node, so we compare the (i, d) components at every node
-- other than a multiplexer.
trace2 :: [([IElem], [DElem])]
trace2 =
  [ ([], [Q]), ([], [Q, Q]), ([], [A 2, Q]), ([INum 2], [Q])
  , ([IPair 0 2], [Q]), ([IPair 0 1], [Q]), ([IPair 0 1], [Q, Q]), ([IPair 1 1], [Q, Q])
  , ([IPair 1 0], [Q, Q]), ([IPair 1 0], [Q, Q, Q]), ([IPair 2 0], [Q, Q, Q])
  , ([INum 2], [Q, Q, Q]), ([INum 2], [A 3, Q, Q]), ([IPair 2 0], [A 3, Q, Q])
  , ([IPair 1 0], [A 3, Q, Q]), ([IPair 1 0], [A 4, Q]), ([IPair 1 1], [A 4, Q])
  , ([IPair 0 1], [A 4, Q]), ([IPair 0 1], [A 5]), ([IPair 0 2], [A 5]), ([INum 2], [A 5])
  , ([], [A 2, A 5]), ([], [Q, A 5]), ([], [A 5]) ]

paperTraces :: Failures -> IO ()
paperTraces ref = do
  putStrLn "Paper traces"
  let t1 = [ (tokM tok, tokD tok) | (_, _, tok) <- traceRun 100 (compile (prog "(\\x. S x) 3")) ]
  expect ref "(\\x. S x) 3 matches the trace in Section 3" (t1 == trace1)
  let t2 = [ (tokI tok, tokD tok) | (_, k, tok) <- traceRun 1000 (compile (prog "iter 2 (\\x. S x) 3")), k /= KMux ]
  expect ref "iter 2 (\\x. S x) 3 matches the trace in Section 3" (t2 == trace2)

-- 2. Examples ---------------------------------------------------------------------

examples :: Failures -> IO ()
examples ref = do
  putStrLn "Examples"
  mapM_ (check1 ref)
    [ ("add 2 3", 5), ("mult 3 4", 12), ("ack 2 3", 9), ("ack 3 2", 29)
    , ("two two (\\x. S x) 0", 4), ("two two two (\\x. S x) 0", 16)
    , ("iter 0 (\\x. S x) 7", 7), ("let <a, b> = <2, 5> in iter a (\\x. S x) b", 7)
    , ("(\\p. let <a, b> = p in iter b (\\y. S (S y)) a) <1, 3>", 7)
    , ("(\\f. iter 2 f (\\y. S y)) (\\h u. h (S u)) 0", 3)
    , ("let <f, g> = <\\x. S x, \\y. S (S y)> in f (g 0)", 3)
    ]
  where
    check1 r (src, n) = do
      let t = prog (defs ++ src)
          ok = checkProgram t == Right ()
            && evalNat t == Right n
            && fmap fst (runNat fuel (compile t)) == Right n
            && fmap (stripS . fst) (runBackward fuel (compile t) n) == Right initialToken
      expect r (src ++ " = " ++ show n ++ " (checker, evaluator, machine, backwards)") ok

stripS :: Token -> Token
stripS tok = tok { tokS = IM.filter (not . null) (tokS tok) }

-- 3. Rejections -------------------------------------------------------------------

rejections :: Failures -> IO ()
rejections ref = do
  putStrLn "Rejected programs"
  mapM_ (\(src, why) -> expect ref (src ++ "  (" ++ why ++ ")") (checkProgram (prog src) /= Right ()))
    [ ("(\\x. S x) ((\\y. y y) 3)", "y used twice")
    , ("(\\x. 3) 4", "x never used")
    , ("let <a, b> = <1, 2> in a", "b never used")
    , ("iter 2 (\\x. 3) 0", "x never used in the step")
    , ("(\\x. S x) (\\y. y)", "type error: function where N expected")
    , ("\\x. x", "program not of type N")
    , ("iter (\\x. x) (\\y. y) 0", "count is not a number")
    ]
  expect ref "free variable in a definition is reported"
    (either (const True) (const False) (parseProgram "<test>" "f = \\x. y; f 1"))
  -- the step function may have free variables (needed for Ackermann)
  expect ref "step function with a free variable is accepted"
    (checkProgram (prog "(\\g. iter 2 g 0) (\\x. S x)") == Right ())

-- 4. Random programs ------------------------------------------------------------

data Ty = TN | TF Ty Ty | TT Ty Ty deriving (Eq, Show)

nn :: Ty
nn = TF TN TN

type G = StateT Int Gen

freshName :: G Name
freshName = do
  n <- get
  put (n + 1)
  pure ("v" ++ show n)

liftG :: Gen a -> G a
liftG = lift

-- | Randomly split a context into two or three parts.
split2 :: [a] -> G ([a], [a])
split2 xs = do
  is <- liftG (vectorOf (length xs) (choose (0 :: Int, 1)))
  pure ([ x | (x, 0) <- zip xs is ], [ x | (x, 1) <- zip xs is ])

split3 :: [a] -> G ([a], [a], [a])
split3 xs = do
  (a, bc) <- split2 xs
  (b, c) <- split2 bc
  pure (a, b, c)

-- | @gen size ctx ty@: a term of type ty using every variable of ctx
-- exactly once.
gen :: Int -> [(Name, Ty)] -> Ty -> G Term
gen size ctx ty
  | size <= 0 = finish ctx ty
  | otherwise = do
      let s = size - 1
          opts = concat
            [ [ (6, pure (Var x)) | [(x, t)] <- [ctx], t == ty ]
            , [ (3, Num <$> liftG (choose (0, 2))) | null ctx, ty == TN ]
            , [ (3, Succ <$> gen s ctx TN) | ty == TN ]
            , [ (4, lam a b s) | TF a b <- [ty] ]
            , [ (2, pair a b s) | TT a b <- [ty] ]
            , [ (3, app s) ]
            , [ (3, iter s) ]
            , [ (3, iter s) | TF _ _ <- [ty] ]   -- higher-order iteration
            , [ (1, letP s) ]
            ]
      join (liftG (frequency [ (w, pure g) | (w, g) <- opts ]))
  where
    lam a b s = do
      x <- freshName
      Lam x <$> gen s ((x, a) : ctx) b
    pair a b s = do
      (c1, c2) <- split2 ctx
      Pair <$> gen (s `div` 2) c1 a <*> gen (s `div` 2) c2 b
    app s = do
      -- function arguments include N ⊸ N and (N ⊸ N) ⊸ (N ⊸ N), so that
      -- iterators get passed higher-order step functions (like two two)
      a <- liftG (frequency [(4, pure TN), (2, pure nn), (1, pure (TF nn nn))])
      (c1, c2) <- split2 ctx
      App <$> gen (s `div` 2) c1 (TF a ty) <*> gen (s `div` 2) c2 a
    iter s = do
      (c1, c2, c3) <- split3 ctx
      cnt <- if null c1 then Num <$> liftG (choose (0, 3)) else gen 2 c1 TN
      Iter cnt <$> gen (s `div` 2) c2 (TF ty ty) <*> gen (s `div` 2) c3 ty
    letP s = do
      (c1, c2) <- split2 ctx
      x <- freshName
      y <- freshName
      Let x y <$> gen (s `div` 2) c1 (TT TN TN) <*> gen (s `div` 2) ((x, TN) : (y, TN) : c2) ty

-- | Finish off: consume the context and produce the type, without growing.
finish :: [(Name, Ty)] -> Ty -> G Term
finish ctx ty = case ctx of
  [] -> base ty
  [(x, t)] | t == ty -> pure (Var x)
  (x, t) : rest -> case t of
    TN -> do                                  -- iter x (λz.z) (...)
      z <- freshName
      Iter (Var x) (Lam z (Var z)) <$> finish rest ty
    TF a b -> do                              -- (λw. ...) (x base)
      arg <- base a
      w <- freshName
      body <- finish ((w, b) : rest) ty
      pure (App (Lam w body) (App (Var x) arg))
    TT a b -> do
      y <- freshName
      z <- freshName
      Let y z (Var x) <$> finish ((y, a) : (z, b) : rest) ty
  where
    base TN = Num <$> liftG (choose (0, 2))
    base (TF a b) = do
      x <- freshName
      Lam x <$> finish [(x, a)] b
    base (TT a b) = Pair <$> base a <*> base b

genProgram :: Gen Term
genProgram = sized $ \n -> evalStateT (gen (min 12 (2 + n `div` 6)) [] TN) 0

-- Shrinking is not needed to find bugs, but helps to read them: try the
-- immediate subterms of type N.
shrinkTerm :: Term -> [Term]
shrinkTerm t = [ u | u <- children t, checkProgram u == Right () ]
  where
    children s = case s of
      Succ a -> [a]
      App a b -> [a, b]
      Iter a b c -> [a, b, c]
      Pair a b -> [a, b]
      Let _ _ a b -> [a, b]
      Lam _ b -> [b]
      _ -> []

prop_generatorWellTyped :: Property
prop_generatorWellTyped = forAll genProgram $ \t ->
  counterexample (pretty t) (checkProgram t === Right ())

prop_machineAgrees :: Property
prop_machineAgrees = forAllShrink genProgram shrinkTerm $ \t ->
  case evalNat t of
    Left e -> counterexample e False
    Right n | n > 200 -> discard
    Right n -> counterexample (pretty t) $
      case runNat 2000000 (compile t) of
        Left "out of fuel" -> discard
        Left e -> counterexample e False
        Right (m, _) -> classify (iterWithFreeVars t) "iterator with free variables in step or base" $
          classify (higherOrderIter t) "iterator at a function type" (m === n)

prop_reversible :: Property
prop_reversible = forAll genProgram $ \t ->
  case runNat 2000000 (compile t) of
    Left _ -> discard
    Right (n, _) -> counterexample (pretty t) $
      fmap (stripS . fst) (runBackward 2000000 (compile t) n) === Right initialToken

-- | Does some iterator produce a function? (Its base is then a λ or uses
-- a variable of function type; checked by type inference on closed parts.)
higherOrderIter :: Term -> Bool
higherOrderIter t = any isFun (iterTypes t)
  where
    isFun (Right (TArr _ _)) = True
    isFun _ = False
    iterTypes u = case u of
      Iter a b c -> inferType (close c) : concatMap iterTypes [a, b, c]
      Succ a -> iterTypes a
      App a b -> iterTypes a ++ iterTypes b
      Pair a b -> iterTypes a ++ iterTypes b
      Let _ _ a b -> iterTypes a ++ iterTypes b
      Lam _ b -> iterTypes b
      _ -> []
    -- close over free variables so the base can be typed on its own
    close c = foldr Lam c (freeVarsList c)
    freeVarsList = foldr (:) [] . freeVars

iterWithFreeVars :: Term -> Bool
iterWithFreeVars t = case t of
  Iter a b c -> not (null (freeVars b) && null (freeVars c)) || any iterWithFreeVars [a, b, c]
  Succ a -> iterWithFreeVars a
  App a b -> iterWithFreeVars a || iterWithFreeVars b
  Pair a b -> iterWithFreeVars a || iterWithFreeVars b
  Let _ _ a b -> iterWithFreeVars a || iterWithFreeVars b
  Lam _ b -> iterWithFreeVars b
  _ -> False

main :: IO ()
main = do
  ref <- newIORef 0
  paperTraces ref
  examples ref
  rejections ref
  putStrLn "QuickCheck"
  let args = stdArgs { maxSuccess = 1000, maxDiscardRatio = 20 }
  rs <- sequence
    [ quickCheckWithResult args prop_generatorWellTyped
    , quickCheckWithResult args prop_machineAgrees
    , quickCheckWithResult args prop_reversible ]
  fails <- readIORef ref
  let qcFails = length [ () | r <- rs, not (isSuccess r) ]
  if fails + qcFails == 0
    then putStrLn "All tests passed."
    else putStrLn (show (fails + qcFails) ++ " failure(s).") >> exitFailure
