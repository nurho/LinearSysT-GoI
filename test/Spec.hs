-- | The test suite (@cabal test@, a few minutes). It checks each stage of
-- the pipeline against the one before and against the reference
-- evaluator ("Eval"): the machines against the paper's traces and the
-- evaluator, the leaping machine against the reversible one, and the
-- generated C against both machines. The sections:
--
-- 1. The two token traces printed in Mackie (2017), Section 3, step by step.
-- 2. Example programs and the results quoted in the paper.
-- 3. Programs the type system must reject.
-- 4. QuickCheck on random closed, linear, well-typed programs of type N:
--    the token machine agrees with the reference evaluator, and running it
--    backwards from the answer returns to the initial question. Examples
--    and both properties are run under every t-node placement (the
--    paper's, the default; on every root edge; on free-variable edges),
--    without the Section 5 known-base optimisation (which is in the
--    default), and with the Section 5 shared question at S.
-- 2c. The leaping machine ('runJump', linsyst run --jump) gives the
--    evaluator's result on every example and in QuickCheck, under every
--    configuration, and takes exactly (ordinary jumps − steps on answer
--    journeys + journeys) jumps, one leap per journey.
-- 2b. The networks of the paper's own examples have the t nodes the paper
--    draws; one stack per iterator breaks two two unless the base count is
--    known.
-- 2d. Golden numbers: for 13 small programs under six configurations, the
--    result, every statistic of the reversible and the leaping machine, and
--    the trace's length and hash are the numbers pinned in test/Golden.hs
--    (main at 4bcb1f7, 19 Dec 2026). They catch a change that alters both
--    machines, or the C and the machine, in the same way. Regenerate the
--    table only for a deliberate change of behaviour:
--    GOLDEN_PRINT=1 $(cabal list-bin spec) > test/Golden.hs
-- 5. The generated C with -DMEMSTATS reports the same peak token sizes as
--    the Haskell machine (skipped if there is no C compiler).
--    With -DWRITESTATS and -DSTACKSPLIT, under both t-node placements, it
--    gives the same answers, write counts and i+s peak as the machine.
-- 5c. The C's -DJUMP agrees with 'runJump': result, jumps, leaps, peak
--    records, peak m and d, and the peak token, with and without
--    -DSHARE_SUCC, under every network option.
-- 5d. The generated C on 40 random programs (a fixed seed, so a failure can
--    be reproduced), compiled at -O0, agrees with the Haskell machines: the
--    reversible machine (-DCOUNT -DMEMSTATS) and the leaping machine (-DJUMP
--    -DCOUNT -DMEMSTATS -DWRITESTATS), half of them with the shared question
--    (-DSHARE_SUCC, --share); 10 of them on the --per-iterator network.
-- 5e. The code-generation options (--opt=heights with regs, guard, fuse)
--    give the leaping C the same output, counts and statistics as the
--    default, on the golden programs, small examples/ files and random
--    programs chosen because they use the heights option's undo log,
--    under both networks, with and without the shared question; and with
--    small stack sizes they stop with the same overflow as heights alone.
-- 6. The naive closure compiler (CNaive) agrees with the evaluator on every
--    program in examples/, the example list above, and several hundred
--    random programs from the QuickCheck generator (also needs cc).
--
-- SPEC_SECTION=NAME $(cabal list-bin spec) runs one section alone, without
-- QuickCheck; NAME is the section's function (cCodeOpts for 5e; the list is
-- in main).
module Main (main) where

import Control.Exception (IOException, try)
import Control.Monad.State.Strict
import Data.Bits (xor)
import Data.Char (ord)
import Data.IORef
import qualified Data.IntMap.Strict as IM
import Data.List (foldl', intercalate, isInfixOf, isSuffixOf, sort, sortOn)
import Data.Maybe (isJust)
import Data.Word (Word64)
import System.Directory (getTemporaryDirectory, listDirectory, removeFile)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..), die, exitFailure, exitSuccess)
import System.Process (readProcessWithExitCode)
import Test.QuickCheck
import Test.QuickCheck.Gen (unGen)
import Test.QuickCheck.Random (mkQCGen)

import CGen
import CNaive
import Check
import Eval
import Golden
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

exampleList :: [(String, Integer)]
exampleList =
    [ ("add 2 3", 5), ("mult 3 4", 12), ("ack 2 3", 9), ("ack 3 2", 29)
    , ("two two (\\x. S x) 0", 4), ("two two two (\\x. S x) 0", 16)
    , ("iter 0 (\\x. S x) 7", 7), ("let <a, b> = <2, 5> in iter a (\\x. S x) b", 7)
    , ("(\\p. let <a, b> = p in iter b (\\y. S (S y)) a) <1, 3>", 7)
    , ("(\\f. iter 2 f (\\y. S y)) (\\h u. h (S u)) 0", 3)
    , ("let <f, g> = <\\x. S x, \\y. S (S y)> in f (g 0)", 3)
    ]

examples :: Failures -> IO ()
examples ref = do
  forM_ variants $ \(tag, o, cfg) -> do
    putStrLn ("Examples" ++ tag)
    mapM_ (check1 o cfg tag) exampleList
  where
    check1 o cfg tag (src, n) = do
      let t = prog (defs ++ src)
          net = compileOpts o t
          ok = checkProgram t == Right ()
            && evalNat t == Right n
            && fmap fst (runNatWith cfg fuel net) == Right n
            && fmap (stripS . fst) (runBackwardWith cfg fuel net n) == Right initialToken
      expect ref (src ++ " = " ++ show n ++ " (checker, evaluator, machine, backwards" ++ tag ++ ")") ok

-- | The configurations every example and QuickCheck property runs under.
variants :: [(String, Options, Config)]
variants =
  [ ("", defaultOptions, defaultConfig)
  , (", --troot", defaultOptions { optPlacement = TRoot }, defaultConfig)
  , (", --tfree", defaultOptions { optPlacement = TFree }, defaultConfig)
  , (", --no-known-base", defaultOptions { optKnownBase = False }, defaultConfig)
  , (", --share", defaultOptions, Config True) ]

-- 2c. The leaping machine --------------------------------------------------------

-- | The jump run agrees with the evaluator, and its count with the ordinary
-- run's answer journeys.
jumpCheck :: Options -> Config -> Term -> Either String Integer
jumpCheck o cfg t = do
  let net = compileOpts o t
  (n, js) <- runJump cfg fuel net
  (steps, nj, sj) <- answerJourneys cfg fuel net
  ref <- evalNat t
  if n /= ref then Left ("jump gives " ++ show n ++ ", evaluator " ++ show ref)
  else if jsJumps js /= steps - sj + nj || jsJourneys js /= nj
    then Left ("jump count " ++ show (jsJumps js, jsJourneys js) ++ " but ordinary run " ++ show (steps, sj, nj))
  else Right n

jumpExamples :: Failures -> IO ()
jumpExamples ref = forM_ variants $ \(tag, o, cfg) -> do
  putStrLn ("Jump machine" ++ tag)
  forM_ exampleList $ \(src, n) -> do
    let r = jumpCheck o cfg (prog (defs ++ src))
    expect ref (src ++ " = " ++ show n ++ either (" " ++) (const "") r) (r == Right n)

prop_jump :: Options -> Config -> Property
prop_jump o cfg = forAllShrink genProgram shrinkTerm $ \t ->
  case evalNat t of
    Left e -> counterexample e False
    Right n | n > 200 -> discard
    Right _ -> case runNatWith cfg 2000000 (compileOpts o t) of
      Left _ -> discard   -- out of fuel: too big for answerJourneys too
      Right _ -> counterexample (pretty t) $ case jumpCheck o cfg t of
        Right _ -> property True
        Left e -> counterexample e False

-- 2d. Golden numbers -----------------------------------------------------------

goldenPrograms :: [String]
goldenPrograms = map fst exampleList ++ ["(\\x. S x) 3", "iter 2 (\\x. S x) 3"]

goldenConfigs :: [(String, Options, Config)]
goldenConfigs = variants ++ [(", --per-iterator", defaultOptions { optPerIterator = True }, defaultConfig)]

-- | The pinned numbers of one program under one configuration, in order:
--
-- * the reversible machine: result, jumps, max m, max i (i and s), max d,
--   peak i words, peak s words, peak token bits, largest s stack; or [-1]
--   if it gets stuck;
-- * the leaping machine: result, jumps, leaps, max records, max m, max d,
--   peak token bits; or [-1] if it gets stuck;
-- * the trace: its length and a 64-bit FNV-1a hash of 'renderTrace' (not
--   taken for ack 3 2, whose trace has 3.5M steps).
goldenNumbers :: Options -> Config -> String -> [Integer]
goldenNumbers o cfg src = rev ++ leap ++ tr
  where
    net = compileOpts o (prog (defs ++ src))
    rev = case runNatWith cfg fuel net of
      Right (n, st) -> n : map fromIntegral
        [ stJumps st, stMaxM st, stMaxI st, stMaxD st, stPeakIWords st
        , stPeakSWords st, stPeakBits st, stMaxSStack st ]
      Left _ -> [-1]
    leap = case runJump cfg fuel net of
      Right (n, js) -> n : map fromIntegral
        [ jsJumps js, jsJourneys js, jsMaxRecords js, jsMaxM js, jsMaxD js, jsPeakBits js ]
      Left _ -> [-1]
    tr | src == "ack 3 2" = []
       | otherwise = let t = traceRunWith cfg fuel net
                     in [fromIntegral (length t), fromIntegral (fnv1a (renderTrace t))]

-- | Each step of a trace as one line: node and port of arrival, then m, i,
-- the non-empty s stacks and d. Written out here rather than with 'show',
-- so that renaming a constructor does not change the hash.
renderTrace :: [(Port, Kind, Token)] -> String
renderTrace = concatMap line
  where
    line ((n, p), _, Token m i s d) =
      show n ++ "." ++ show p ++ " m=" ++ map dir m ++ " i=" ++ ielems i
      ++ " s=" ++ intercalate ";" [ show j ++ ":" ++ ielems es | (j, es) <- IM.toList s, not (null es) ]
      ++ " d=" ++ intercalate "," (map delem d) ++ "\n"
    dir L = 'l'
    dir R = 'r'
    ielems = intercalate "," . map ielem
    ielem (INum k) = show k
    ielem (IPair a b) = show a ++ ":" ++ show b
    delem Q = "*"
    delem (A k) = show k

fnv1a :: String -> Word64
fnv1a = foldl' (\h c -> (h `xor` fromIntegral (ord c)) * 1099511628211) 14695981039346656037

goldenTests :: Failures -> IO ()
goldenTests ref = do
  putStrLn "Golden numbers (test/Golden.hs)"
  forM_ goldenConfigs $ \(tag, o, cfg) -> do
    let bad = [ (src, want, got) | src <- goldenPrograms
                                 , let got = goldenNumbers o cfg src
                                       want = lookup (src, tag) [ ((p, t), ns) | (p, t, ns) <- golden ]
                                 , want /= Just got ]
    expect ref (show (length goldenPrograms) ++ " programs" ++ tag) (null bad)
    forM_ bad $ \(src, want, got) ->
      putStrLn ("        " ++ src ++ "\n          pinned " ++ maybe "nothing" show want ++ "\n          now    " ++ show got)

-- | test/Golden.hs from the current machines (GOLDEN_PRINT=1).
printGolden :: IO ()
printGolden = do
  putStrLn "-- | Pinned numbers for the golden tests (test/Spec.hs, section 2d)."
  putStrLn "-- Generated by GOLDEN_PRINT=1 $(cabal list-bin spec) > test/Golden.hs;"
  putStrLn "-- regenerate only for a deliberate change of behaviour. See"
  putStrLn "-- 'goldenNumbers' in test/Spec.hs for what each number is."
  putStrLn "module Golden (golden) where"
  putStrLn ""
  putStrLn "-- | (program, configuration, numbers)"
  putStrLn "golden :: [(String, String, [Integer])]"
  putStrLn "golden ="
  let rows = [ (src, tag, goldenNumbers o cfg src) | (tag, o, cfg) <- goldenConfigs, src <- goldenPrograms ]
  forM_ (zip [0 :: Int ..] rows) $ \(k, row) ->
    putStrLn ((if k == 0 then "  [ " else "  , ") ++ show row)
  putStrLn "  ]"

-- 2b. The paper's networks -----------------------------------------------------

tNodes :: Net -> Int
tNodes net = length [ () | k <- IM.elems (netNodes net), isT k ]
  where
    isT (KTag _) = True
    isT (KTagK _ _) = True
    isT _ = False

paperNets :: Failures -> IO ()
paperNets ref = do
  putStrLn "The paper's networks"
  let nt o src = tNodes (compileOpts o (prog (defs ++ src)))
      d = defaultOptions
      tr = d { optPlacement = TRoot }
      tf = d { optPlacement = TFree }
  -- p. 9: the network of iter 2 (λx.Sx) 3 has no t node
  expect ref "iter 2 (\\x. S x) 3 has no t node (p. 9)" (nt d "iter 2 (\\x. S x) 3" == 0)
  -- Fig. 2: Ackermann has a single t node, on the edge of g
  expect ref "ack 2 3 has one t node (Fig. 2)" (nt d "ack 2 3" == 1)
  expect ref "--troot puts a t node on every root edge (4 for ack)" (nt tr "ack 2 3" == 4)
  -- mult's step (add n) has one free variable: one t node either way, but
  -- on its root edge by default and on n's edge with --tfree
  let stepRootTags o =
        let net = compileOpts o (prog (defs ++ "mult 2 3"))
        in length [ () | (k, KTag _) <- IM.toList (netNodes net)
                       , let (a, p) = target net (k, 1)
                       , IM.lookup a (netNodes net) == Just KMux, p == 0 ]
  expect ref "mult: the step's t node is on its root edge (p. 8)" (stepRootTags d == 1 && stepRootTags tf == 0)
  -- Section 5's known-base optimisation is the default: two two's literal
  -- base counts give KTagK nodes, and --no-known-base gives plain t nodes
  let kNodes o = length [ () | KTagK _ _ <- IM.elems (netNodes (compileOpts o (prog (defs ++ "two two (\\x. S x) 0")))) ]
  expect ref "known base is the default: two two has KTagK nodes" (optKnownBase d && kNodes d > 0)
  expect ref "--no-known-base: two two has no KTagK node" (kNodes d { optKnownBase = False } == 0)
  -- README decision 3: one stack per iterator breaks two two, unless the
  -- base count is known (Section 5), as it is in all of the paper's examples
  let twotwo o = fmap fst (runNat fuel (compileOpts o (prog (defs ++ "two two (\\x. S x) 0"))))
      perIt = d { optPerIterator = True, optKnownBase = False }
  expect ref "one stack per iterator: two two gets stuck" (either (const True) (const False) (twotwo perIt))
  expect ref "one stack per iterator and known base: two two = 4" (twotwo perIt { optKnownBase = True } == Right 4)
  expect ref "one stack per iterator and known base, --tfree: two two = 4"
    (twotwo perIt { optKnownBase = True, optPlacement = TFree } == Right 4)
  -- ... but not when the inner count is computed (found by QuickCheck)
  let computed = prog (defs ++ "two (\\f x. iter (S 0) f x) (\\y. S y) 0")
  expect ref "one stack per iterator and known base: stuck when a count is computed"
    (evalNat computed == Right 1
     && either (const True) (const False) (runNat fuel (compileOpts perIt { optKnownBase = True } computed))
     && fmap fst (runNat fuel (compile computed)) == Right 1)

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
            , [ (3, tower s) | small ty ]
            , [ (3, numeral ctx) | isNumeralTy ty ]
            ]
      join (liftG (frequency [ (w, pure g) | (w, g) <- opts ]))
  where
    -- Church-numeral towers such as  two two (λx.Sx) 0:
    --
    --   N_d N_{d-1} … N_0 step base      with  N_i = λf x. iter k_i f x : E_{i+2}
    --
    -- where E_0 = ty and E_{i+1} = E_i ⊸ E_i. Each N_i with i ≥ 1 is an
    -- iterator at a function type whose step and base are both free
    -- variables, and its step argument is itself an iterator. The token then
    -- leaves the iterator through the base and comes back in through the
    -- step function, which is what the shared-stack bug in README decision 3
    -- got wrong.
    tower s = do
      d <- liftG (frequency [(1, pure 0), (5, pure 1), (2, pure 2)])
      (cStep, cBase, cNums) <- split3 ctx
      nums <- mapM numeral =<< splitN (d + 1) cNums   -- N_0 … N_d
      let hd = foldl App (last nums) (reverse (init nums))
      step <- gen (s `div` 3) cStep (TF ty ty)
      b <- gen (s `div` 3) cBase ty
      pure (App (App hd step) b)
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

-- | Only build towers over small types, so the E_i stay readable.
small :: Ty -> Bool
small TN = True
small (TF TN TN) = True
small _ = False

-- | Is the type (A ⊸ A) ⊸ A ⊸ A for some A, the type of a numeral?
isNumeralTy :: Ty -> Bool
isNumeralTy (TF (TF a a') (TF b c)) = a == a' && a == b && a == c
isNumeralTy _ = False

-- | A numeral @λf x. iter k f x@ (it has every type (A ⊸ A) ⊸ A ⊸ A),
-- sometimes with the step η-expanded. The count uses the context if there
-- is one, so every variable is still used exactly once.
numeral :: [(Name, Ty)] -> G Term
numeral ctx = do
  f <- freshName
  x <- freshName
  cnt <- if null ctx
           then Num <$> liftG (frequency [(1, pure 0), (2, pure 1), (5, pure 2)])
           else gen 1 ctx TN
  eta <- liftG (frequency [(4, pure False), (1, pure True)])
  stepT <- if eta
             then do y <- freshName; pure (Lam y (App (Var f) (Var y)))
             else pure (Var f)
  pure (Lam f (Lam x (Iter cnt stepT (Var x))))

-- | Randomly split a context into n parts.
splitN :: Int -> [a] -> G [[a]]
splitN n xs
  | n <= 1 = pure [xs]
  | otherwise = do
      (a, rest) <- split2 xs
      (a :) <$> splitN (n - 1) rest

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

-- Shrinking is not needed to find bugs, but helps to read them. Try
-- replacing the program by one of its subterms, replacing any subterm by
-- one of its own subterms, and lowering numbers; keep the candidates the
-- checker accepts.
shrinkTerm :: Term -> [Term]
shrinkTerm t = [ u | u <- candidates t, checkProgram u == Right () ]
  where
    candidates s = children s ++ inside s
    children s = case s of
      Succ a -> [a]
      App a b -> [a, b]
      Iter a b c -> [a, b, c]
      Pair a b -> [a, b]
      Let _ _ a b -> [a, b]
      Lam _ b -> [b]
      Num n -> [ Num m | m <- [0 .. n - 1] ]
      _ -> []
    inside s = case s of
      Succ a -> Succ <$> candidates a
      App a b -> [ App a' b | a' <- candidates a ] ++ [ App a b' | b' <- candidates b ]
      Iter a b c -> [ Iter a' b c | a' <- candidates a ] ++ [ Iter a b' c | b' <- candidates b ]
                    ++ [ Iter a b c' | c' <- candidates c ]
      Pair a b -> [ Pair a' b | a' <- candidates a ] ++ [ Pair a b' | b' <- candidates b ]
      Let x y a b -> [ Let x y a' b | a' <- candidates a ] ++ [ Let x y a b' | b' <- candidates b ]
      Lam x b -> Lam x <$> candidates b
      _ -> []

prop_generatorWellTyped :: Property
prop_generatorWellTyped = forAll genProgram $ \t ->
  counterexample (pretty t) (checkProgram t === Right ())

machineAgreesWith :: Options -> Config -> Property
machineAgreesWith o cfg = forAllShrink genProgram shrinkTerm $ \t ->
  case evalNat t of
    Left e -> counterexample e False
    Right n | n > 200 -> discard
    Right n -> counterexample (pretty t) $
      case runNatWith cfg 2000000 (compileOpts o t) of
        Left "out of fuel" -> discard
        Left e -> counterexample e False
        Right (m, _) -> classify (iterWithFreeVars t) "iterator with free variables in step or base" $
          classify (numeralTower t) "numeral applied to a numeral (like two two)" $
          classify (higherOrderIter t) "iterator at a function type" (m === n)

reversibleWith :: Options -> Config -> Property
reversibleWith o cfg = forAllShrink genProgram shrinkTerm $ \t ->
  case runNatWith cfg 2000000 (compileOpts o t) of
    Left _ -> discard
    Right (n, _) -> counterexample (pretty t) $
      fmap (stripS . fst) (runBackwardWith cfg 2000000 (compileOpts o t) n) === Right initialToken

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

-- | Does a numeral λf x. iter k f x get applied to another numeral? This is
-- the shape (two two …) of README decision 3.
numeralTower :: Term -> Bool
numeralTower t = case t of
  App a b -> (isNum (headOf a) && isNum b) || numeralTower a || numeralTower b
  Iter a b c -> any numeralTower [a, b, c]
  Succ a -> numeralTower a
  Pair a b -> numeralTower a || numeralTower b
  Let _ _ a b -> numeralTower a || numeralTower b
  Lam _ b -> numeralTower b
  _ -> False
  where
    headOf (App a _) = headOf a
    headOf u = u
    isNum (Lam f (Lam x (Iter _ s (Var x')))) = x == x' && (s == Var f || isEta f s)
    isNum _ = False
    isEta f (Lam y (App (Var f') (Var y'))) = f == f' && y == y'
    isEta _ _ = False

-- 5. Memory statistics of the generated C ---------------------------------------

-- | Compile each example to C with -DMEMSTATS, run it and compare the peaks
-- it prints with the Haskell machine's. (Without -DSHARE_SUCC, which the
-- Haskell machine does not model.)
cMemStats :: Failures -> IO ()
cMemStats ref = do
  putStrLn "C -DMEMSTATS peaks agree with the Haskell machine"
  cc <- try (readProcessWithExitCode "cc" ["--version"] "") :: IO (Either IOException (ExitCode, String, String))
  case cc of
    Right (ExitSuccess, _, _) -> do
      tmp <- getTemporaryDirectory
      mapM_ (one tmp) (zip [0 :: Int ..] exampleList)
    _ -> putStrLn "  skip  no C compiler (cc) found"
  where
    one tmp (k, (src, _)) = do
      let t = prog (defs ++ src)
          cfile = tmp ++ "/linsyst-memstats-" ++ show k ++ ".c"
          exe = tmp ++ "/linsyst-memstats-" ++ show k
      writeFile cfile (emitC src (compile t))
      (ec, _, err) <- readProcessWithExitCode "cc" ["-O1", "-DMEMSTATS", "-o", exe, cfile] ""
      got <- case ec of
        ExitSuccess -> do
          (_, out, err') <- readProcessWithExitCode exe [] ""
          removeFile exe
          pure (Right (out, memLine err'))
        _ -> pure (Left err)
      removeFile cfile
      let want = case runNat fuel (compile t) of
            Right (n, st) -> Right ( show n
                                   , [ ("peak_m_bits", stMaxM st), ("peak_i_words", stPeakIWords st)
                                     , ("peak_s_words", stPeakSWords st), ("peak_d_words", stMaxD st)
                                     , ("peak_token_bits", stPeakBits st) ] )
            Left e -> Left e
      case (got, want) of
        (Right (out, kvs), Right (n, ws)) -> do
          let ok = words out == [n] && all (\(key, v) -> lookup key kvs == Just v) ws
          expect ref (src ++ ": " ++ unwords [ key ++ "=" ++ show v | (key, v) <- ws ]) ok
          unless ok (putStrLn ("        C printed " ++ show out ++ " " ++ show kvs))
        (Left e, _) -> expect ref (src ++ ": C compile failed: " ++ e) False
        (_, Left e) -> expect ref (src ++ ": machine failed: " ++ e) False
    -- "memstats key=value ..." -> [(key, value)]
    memLine err = [ (key, read (drop 1 v)) | l <- lines err, ("memstats" : kvs) <- [words l]
                                          , kv <- kvs, let (key, v) = break (== '=') kv
                                          , key /= "peak_token_bytes", key /= "peak_rss_kb" ]

-- 5b. -DWRITESTATS and -DSTACKSPLIT -----------------------------------------------

-- | Writes to the token in one step, from the node, the arrival port and the
-- token on arrival, by the rules documented in CGen's runtime:
-- (m bits, i pushed, i updated, s pushed, d pushed, d updated).
stepWrites :: Kind -> Int -> Token -> [Int]
stepWrites k p tok = case (k, p) of
  (KNum _, 0)   -> [0, 0, 0, 0, 0, 1]
  (KSucc, 0)    -> case tokD tok of Q : _ -> [0, 0, 0, 0, 1, 0]; _ -> [0, 0, 0, 0, 1, 1]
  (KSucc, 1)    -> case tokD tok of _ : Q : _ | isA (tokD tok) -> [0, 0, 0, 0, 0, 1]; _ -> zero
  (KMux, 0)     -> zero
  (KMux, _)     -> [1, 0, 0, 0, 0, 0]
  (KIterI, 1)   -> [0, 0, 0, 0, 1, 0]
  (KIterI, 0)   -> case tokD tok of A _ : _ -> [0, 1, 0, 0, 0, 0]; _ -> zero
  (KIterI, 2)   -> [0, 0, 0, 0, 1, 0]
  (KCnt, 1)     -> [0, 0, 2, 0, 0, 0]
  (KCnt, _)     -> [0, 0, 1, 0, 0, 0]
  (KCnt', 0)    -> case tokI tok of IPair _ 0 : _ -> zero; _ -> [0, 0, 1, 0, 0, 0]
  (KCnt', _)    -> [0, 0, 1, 0, 0, 0]
  (KTag _, 1)   -> case tokI tok of e : _ -> [0, 0, 0, ielemWords e, 0, 0]; _ -> zero
  (KTag j, 0)   -> case IM.findWithDefault [] j (tokS tok) of e : _ -> [0, ielemWords e, 0, 0, 0, 0]; _ -> zero
  (KTagK _ _, 0) -> [0, 1, 0, 0, 0, 0]
  _             -> zero
  where
    zero = [0, 0, 0, 0, 0, 0]
    isA (A _ : _) = True
    isA _ = False

-- | Compile each example with -DWRITESTATS -DMEMSTATS -DSTACKSPLIT, under
-- every placement (with the known-base optimisation, the default) and
-- without known-base, and compare with
-- the Haskell machine: the result, the write counts (summed over its
-- trace) and the peak entries of i and s together. With -DSHARE_SUCC
-- -DCOUNT, compare the result, the jumps (the C also counts the first jump
-- from the root) and the peak heights of m and d with the Haskell machine
-- run with the shared question ('cfgShare').
cWriteStats :: Failures -> IO ()
cWriteStats ref = do
  putStrLn "C -DWRITESTATS and -DSTACKSPLIT agree with the Haskell machine"
  ok <- haveCC
  if not ok then putStrLn "  skip  no C compiler (cc) found" else do
    tmp <- getTemporaryDirectory
    sequence_ [ one tmp v k ex | v <- take 4 variants, (k, ex) <- zip [0 :: Int ..] exampleList ]
  where
    one tmp (tag, o, _) k (src, n) = do
      let t = prog (defs ++ src)
          net = compileOpts o t
          base = tmp ++ "/linsyst-writes-" ++ filter (`elem` ['a'..'z']) tag ++ show k
          trace = traceRun fuel net
          -- the C also counts the initial question, pushed before the first step
          ws = foldr (zipWith (+)) [0, 0, 0, 0, 1, 0] [ stepWrites kd p tok | ((_, p), kd, tok) <- trace ]
          wantKeys = zip ["m_bits", "i_push_words", "i_update_words", "s_push_words", "d_push_words", "d_update_words"] ws
          wantMaxI = either (const (-1)) (stMaxI . snd) (runNat fuel net)
      writeFile (base ++ ".c") (emitC src net)
      r1 <- build base ["-DWRITESTATS", "-DMEMSTATS", "-DSTACKSPLIT"]
      r2 <- build base ["-DWRITESTATS", "-DSHARE_SUCC", "-DCOUNT"]
      removeFile (base ++ ".c")
      case (r1, r2) of
        (Right (out, err), Right (out2, err2)) -> do
          let kv w0 = [ (key, read (drop 1 v) :: Int) | l <- lines err, (w : kvs) <- [words l], w == w0
                                                      , kv' <- kvs, let (key, v) = break (== '=') kv' ]
              wkv = kv "writestats"
              -- "jumps J  max m M  max i I  max d D"
              counts = [ (read a, read b, read c) | l <- lines err2
                       , ["jumps", a, "max", "m", b, "max", "i", _, "max", "d", c] <- [words l] ] :: [(Int, Int, Int)]
              wantShare = case runNatWith (Config True) fuel net of
                Right (_, st) -> [(stJumps st + 1, stMaxM st, stMaxD st)]
                Left _ -> []
              good = words out == [show n] && words out2 == [show n]
                     && all (\(key, v) -> lookup key wkv == Just v) wantKeys
                     && lookup "peak_is_entries" (kv "stacksplit") == Just wantMaxI
                     && counts == wantShare
          expect ref (src ++ tag ++ ": " ++ unwords [ key ++ "=" ++ show v | (key, v) <- wantKeys ]
                      ++ "; shared S: jumps, max m, max d = " ++ show wantShare) good
          unless good (putStrLn ("        C printed " ++ show (out, out2) ++ " " ++ show (wkv, kv "stacksplit", counts)))
        (Left e, _) -> expect ref (src ++ ": " ++ e) False
        (_, Left e) -> expect ref (src ++ ": " ++ e) False
    build base flags = do
      (ec, _, err) <- readProcessWithExitCode "cc" (["-O1"] ++ flags ++ ["-o", base, base ++ ".c"]) ""
      case ec of
        ExitSuccess -> do
          (_, out, err') <- readProcessWithExitCode base [] ""
          removeFile base
          pure (Right (out, err'))
        _ -> pure (Left ("C compile failed: " ++ take 2000 err))

-- 5c. -DJUMP -------------------------------------------------------------------

cJump :: Failures -> IO ()
cJump ref = do
  putStrLn "C -DJUMP agrees with the Haskell jump machine"
  ok <- haveCC
  if not ok then putStrLn "  skip  no C compiler (cc) found" else do
    tmp <- getTemporaryDirectory
    sequence_ [ one tmp v share k ex | v <- take 4 variants, share <- [False, True]
                                     , (k, ex) <- zip [0 :: Int ..] exampleList ]
  where
    one tmp (tag, o, _) share k (src, n) = do
      let t = prog (defs ++ src)
          net = compileOpts o t
          base = tmp ++ "/linsyst-jump-" ++ filter (`elem` ['a'..'z']) tag ++ show share ++ show k
          flags = ["-DJUMP", "-DCOUNT", "-DMEMSTATS"] ++ [ "-DSHARE_SUCC" | share ]
      writeFile (base ++ ".c") (emitC src net)
      (ec, _, cerr) <- readProcessWithExitCode "cc" (["-O1"] ++ flags ++ ["-o", base, base ++ ".c"]) ""
      removeFile (base ++ ".c")
      let name = src ++ tag ++ (if share then ", -DSHARE_SUCC" else "")
      case ec of
        ExitSuccess -> do
          (_, out, err) <- readProcessWithExitCode base [] ""
          removeFile base
          let ws = concatMap words (lines err)
              kv key = [ read (drop 1 v) :: Int | w <- ws, let (k', v) = break (== '=') w, k' == key ]
              after w = [ read x :: Int | (a, x) <- zip ws (drop 1 ws), a == w ]
              got = ( words out, take 1 (after "jumps"), take 1 (drop 1 (after "jumps"))
                    , kv "peak_records", kv "peak_m_bits", kv "peak_d_words", kv "peak_token_bits" )
              want = case runJump (Config share) fuel net of
                Right (v, js) -> ( [show v], [jsJumps js + 1], [jsJourneys js], [jsMaxRecords js]
                                 , [jsMaxM js], [jsMaxD js], [jsPeakBits js] )
                Left e -> ([e], [], [], [], [], [], [])
              good = got == want && words out == [show n]
          expect ref (name ++ ": " ++ show want) good
          unless good (putStrLn ("        C printed " ++ show got))
        _ -> expect ref (name ++ ": C compile failed: " ++ take 2000 cerr) False

-- 5d. The generated C on random programs ---------------------------------------

-- | Random programs for the C tests: deterministic (fixed seeds), small
-- results, and runs the Haskell machine finishes in 200,000 jumps under
-- the given network options.
randomPrograms :: Options -> Int -> [Term]
randomPrograms o n = take n
  [ t | k <- [1 ..], let t = unGen genProgram (mkQCGen k) (k `mod` 40)
      , Right v <- [evalNat t], v <= 1000
      , Right _ <- [runNatWith defaultConfig 200000 (compileOpts o t)] ]

cRandom :: Failures -> IO ()
cRandom ref = do
  putStrLn "C on random programs agrees with the Haskell machines"
  ok <- haveCC
  if not ok then putStrLn "  skip  no C compiler (cc) found" else do
    tmp <- getTemporaryDirectory
    let perIt = defaultOptions { optPerIterator = True }
        cases = [ ("", defaultOptions, Config share, t)
                | (k, t) <- zip [0 :: Int ..] (randomPrograms defaultOptions 30), let share = odd k ]
             ++ [ (", --per-iterator", perIt, defaultConfig, t) | t <- randomPrograms perIt 10 ]
    results <- mapM (one tmp) (zip [0 :: Int ..] cases)
    forM_ [("", "30 programs"), (", --per-iterator", "10 programs")] $ \(tag, what) -> do
      let bad = [ e | (tag', Just e) <- results, tag' == tag ]
      expect ref (what ++ tag ++ ": reversible and leaping C = Haskell") (null bad)
      mapM_ (putStrLn . ("        " ++)) (take 3 bad)
  where
    one tmp (k, (tag, o, cfg, t)) = do
      let net = compileOpts o t
          base = tmp ++ "/linsyst-random-" ++ show k
          share = [ "-DSHARE_SUCC" | cfgShare cfg ]
      writeFile (base ++ ".c") (emitC (pretty t) net)
      rev <- compileRun base (["-DCOUNT", "-DMEMSTATS"] ++ share)
      leap <- compileRun base (["-DJUMP", "-DCOUNT", "-DMEMSTATS", "-DWRITESTATS"] ++ share)
      removeFile (base ++ ".c")
      let wantRev = case runNatWith cfg fuel net of
            Right (n, st) -> Right ( [show n], [stJumps st + 1, stMaxM st, stMaxD st]
                                   , [stMaxM st, stPeakIWords st, stPeakSWords st, stMaxD st, stPeakBits st] )
            Left e -> Left e
          wantLeap = case runJump cfg fuel net of
            Right (v, js) -> Right ( [show v], [jsJumps js + 1, jsJourneys js, jsMaxRecords js]
                                   , [jsMaxRecords js, jsMaxM js, jsMaxD js, jsPeakBits js], True )
            Left e -> Left e
          gotRev = fmap (\(out, err) ->
            ( words out, take 1 (after err "jumps") ++ take 1 (after err "m") ++ take 1 (after err "d")
            , kvs err ["peak_m_bits", "peak_i_words", "peak_s_words", "peak_d_words", "peak_token_bits"] )) rev
          gotLeap = fmap (\(out, err) ->
            ( words out, take 2 (after err "jumps") ++ take 1 (after err "records")
            , kvs err ["peak_records", "peak_m_bits", "peak_d_words", "peak_token_bits"]
            , length (kvs err ["arena_write_bytes", "record_write_bytes"]) == 2 )) leap
          name = pretty t ++ tag ++ (if cfgShare cfg then ", -DSHARE_SUCC" else "")
          problem
            | gotRev /= wantRev = Just (name ++ "\n          reversible: C " ++ show gotRev ++ ", Haskell " ++ show wantRev)
            | gotLeap /= wantLeap = Just (name ++ "\n          leaping: C " ++ show gotLeap ++ ", Haskell " ++ show wantLeap)
            | otherwise = Nothing
      pure (tag, problem)
    -- the numbers after a word in the -DCOUNT lines
    -- ("jumps J  max m M  max i I  max d D", "answer jumps A  max records R")
    after err w = let xs = concatMap words (lines err)
                  in [ read x :: Int | (a, x) <- zip xs (drop 1 xs), a == w ]
    kvs err keys = [ read (drop 1 v) :: Int | key <- keys, w <- concatMap words (lines err)
                                             , let (key', v) = break (== '=') w, key' == key ]
    compileRun base flags = do
      (ec, _, cerr) <- readProcessWithExitCode "cc" (["-O0"] ++ flags ++ ["-o", base, base ++ ".c"]) ""
      case ec of
        ExitSuccess -> do
          (_, out, err) <- readProcessWithExitCode base [] ""
          removeFile base
          pure (Right (out, err))
        _ -> pure (Left ("C compile failed: " ++ take 2000 cerr))

-- 5e. Code-generation options ------------------------------------------------

-- | The leaping machine's C with code-generation options (heights alone and
-- with regs, guard and fuse) against the default leaping C and the Haskell
-- leaping machine. Under -DJUMP -DCOUNT -DMEMSTATS -DWRITESTATS, every C
-- must print the same: result, exit status and stuck message, jump and leap
-- counts, heights, peak records, every token peak and every token write.
-- Only the lines about how records are stored (jumpstats, jumpwrites:
-- arena against undo log) differ, and with fuse the line "fused jumps F
-- executed blocks B", where F + B must be the jumps. Each must also agree with 'runJump' on
-- the result, jumps, leaps and peak records, where 'runJump' finishes in
-- 2,000,000 jumps (the final token is checked by both). Programs: the
-- golden programs, the small examples/ files and random programs that use
-- the undo log ('undoPrograms'), under
-- the default network and --per-iterator, with and without the shared
-- question. On the golden programs the options' reversible C (no -DJUMP)
-- must be the default's once preprocessed.
cCodeOpts :: Failures -> IO ()
cCodeOpts ref = do
  putStrLn "C code options (--opt=heights with regs, guard, fuse) agree with the default leaping C"
  ok <- haveCC
  if not ok then putStrLn "  skip  no C compiler (cc) found" else do
    tmp <- getTemporaryDirectory
    files <- forM optExampleFiles $ \f -> do
      src <- readFile ("examples/" ++ f ++ ".lst")
      pure ("examples/" ++ f ++ ".lst", either error id (parseProgram f src))
    let perIt = defaultOptions { optPerIterator = True }
        configs = [ (nt ++ (if sh then ", --share" else ""), o, Config sh)
                  | (nt, o) <- [("", defaultOptions), (", --per-iterator", perIt)], sh <- [False, True] ]
        golden = [ (src, prog (defs ++ src)) | src <- goldenPrograms ]
        randoms = [ (pretty t, t, c) | c@(_, o, cfg) <- configs, t <- undoPrograms o cfg 10 ]
        groups = [ ("the golden programs", [ (n, t, c) | (n, t) <- golden, c <- configs ], True, False)
                 , ("small examples/ files", [ (n, t, c) | (n, t) <- files, c <- configs ], False, True)
                 , ("random programs that use the undo log", randoms, False, False) ]
    forM_ (zip [0 :: Int ..] groups) $ \(g, (what, cases, withRev, withO1)) -> do
      results <- mapM (one tmp withRev withO1) (zip [ g * 1000 + k | k <- [0 ..] ] cases)
      let bad = [ e | (Left e, _) <- results ]
          undo = maximum (0 : [ u | (_, u) <- results ])
      expect ref (show (length cases) ++ " cases, " ++ what ++ " (undo log up to " ++ show undo ++ " entries)") (null bad)
      mapM_ (putStrLn . ("        " ++)) (take 3 bad)
    overflows tmp
  where
    optVariants = ("default", defaultCodeOpts) : [ (name, either error id (parseCodeOpts name)) | name <- heightsVariants ]
    -- every pair of settings of regs, guard and fuse occurs, and all three
    heightsVariants = ["heights", "heights,regs,guard", "heights,regs,fuse", "heights,guard,fuse", "heights,regs,guard,fuse"]
    -- Overflows: with each stack's size set just below what a program
    -- needs, every heights variant stops as plain heights does (the same
    -- message and exit status), whether by a check or by a guard page; and
    -- at exactly the size it needs, each runs to the end.
    overflows tmp = do
      cases <- fmap concat $ forM ["ack3-2", "mult"] $ \f -> do
        src <- readFile ("examples/" ++ f ++ ".lst")
        let t = either error id (parseProgram f src)
        pure [ (f, t, sh, lim) | sh <- [False, True]
                               , lim <- ["-DMMAX=1", "-DMMAX=2", "-DIMAX=1", "-DIMAX=2", "-DDMAX=3", "-DSMAX=1", "-DRMAX=3", "-DULMAX=1"] ]
      results <- forM (zip [0 :: Int ..] cases) $ \(k, (f, t, sh, lim)) -> do
        let base = tmp ++ "/linsyst-ovf-" ++ show k
            flags = ["-O1", "-DJUMP", lim] ++ [ "-DSHARE_SUCC" | sh ]
        outs <- forM ["heights", "heights,guard", "heights,fuse", "heights,regs,guard,fuse"] $ \v -> do
          writeFile (base ++ ".c") (emitCWith (either error id (parseCodeOpts v)) (pretty t) (compileOpts defaultOptions t))
          r <- runC base flags
          removeFile (base ++ ".c")
          pure (v, fmap (\(ec, out, err) -> (ec, out, filter (\l -> take 12 l /= "peak_rss_kb=") err)) r)
        pure $ case outs of
          (_, Right r0) : rest -> ( [ f ++ " " ++ unwords flags ++ ": --opt=" ++ v ++ " gives " ++ show r ++ ", heights " ++ show r0
                                    | (v, r) <- rest, r /= Right r0 ]
                                  , case r0 of (ExitFailure 2, _, _) -> 1; _ -> 0 :: Int )
          _ -> ([f ++ " " ++ unwords flags ++ ": " ++ show outs], 0)
      let bad = concatMap fst results
      expect ref (show (length cases) ++ " cases of small stack sizes: the same stop or result under every heights variant ("
                  ++ show (sum (map snd results)) ++ " stop with an overflow)") (null bad)
      mapM_ (putStrLn . ("        " ++)) (take 3 bad)
    -- Every variant is built at -O0 with all the statistics (MEMSTATS makes
    -- -O1 builds slow), and for the examples/ files without --per-iterator
    -- also at -O1 with -DCOUNT. The reversible C is compared before
    -- compiling: preprocessed without -DJUMP, every variant's must be the
    -- default's, token for token.
    one tmp withRev withO1 (k, (name, t, (ctag, o, cfg))) = do
      let net = compileOpts o t
          base = tmp ++ "/linsyst-opt-" ++ show k
          share = [ "-DSHARE_SUCC" | cfgShare cfg ]
          none = pure (Right (ExitSuccess, "", []))
      outs <- forM optVariants $ \(_, co) -> do
        writeFile (base ++ ".c") (emitCWith co (pretty t) net)
        leap <- runC base (["-O0", "-DJUMP", "-DCOUNT", "-DMEMSTATS", "-DWRITESTATS"] ++ share)
        o1 <- if withO1 && not (optPerIterator o) then runC base (["-O1", "-DJUMP", "-DCOUNT"] ++ share) else none
        rev <- if withRev then preprocess base (["-DCOUNT", "-DMEMSTATS", "-DWRITESTATS"] ++ share) else none
        removeFile (base ++ ".c")
        pure (leap, o1, rev)
      let label = name ++ ctag
          undo = maximum (0 : [ u | (Right (_, _, err), _, _) <- outs, u <- kv err "peak_undo_entries" ])
          problem = case [ (vt, l, o1, r) | ((vt, _), (l, o1, r)) <- zip optVariants outs ] of
            vs@((_, Right l0, Right o0, Right r0) : rest) ->
              case [ vt | (vt, l, o1, r) <- rest, fmap norm l /= Right (norm l0) || fmap norm o1 /= Right (norm o0) || r /= Right r0
                                              || fmap (\(_, _, e) -> kv e "peak_records") l /= Right (kv (third l0) "peak_records")
                                              || fmap (fusedOk vt) l /= Right True ] of
                vt : _ -> Just (label ++ ": --opt=" ++ vt ++ " differs from the default\n          default "
                                ++ show (norm l0, norm o0) ++ "\n          " ++ vt ++ " "
                                ++ show [ (fmap norm l, fmap norm o1, r == Right r0) | (v, l, o1, r) <- vs, v == vt ])
                [] -> haskell label l0
            vs -> Just (label ++ ": " ++ show [ e | (_, Left e, _, _) <- vs ] ++ show [ e | (_, _, Left e, _) <- vs ]
                        ++ show [ e | (_, _, _, Left e) <- vs ])
          haskell label' (ec, out, err) = case runJump cfg 2000000 net of
            Left "out of fuel" -> Nothing
            Left e -> if ec /= ExitSuccess then Nothing else Just (label' ++ ": Haskell stuck (" ++ e ++ ") but C printed " ++ out)
            Right (v, js)
              | ec == ExitSuccess && words out == [show v] && take 2 (after err "jumps") == [jsJumps js + 1, jsJourneys js]
                && kv err "peak_records" == [jsMaxRecords js] -> Nothing
              | otherwise -> Just (label' ++ ": C " ++ show (ec, out, after err "jumps", kv err "peak_records")
                                   ++ ", Haskell " ++ show (v, jsJumps js + 1, jsJourneys js, jsMaxRecords js))
      pure (maybe (Right ()) Left problem, undo)
    third (_, _, c) = c
    -- with fuse, -DCOUNT also prints "fused jumps F  executed blocks B",
    -- and F + B is the jump count; without it there is no such line
    fusedOk vt (_, _, err) = case [ words l | l <- err, take 11 l == "fused jumps" ] of
      [["fused", "jumps", f, "executed", "blocks", b]] -> "fuse" `isInfixOf` vt && take 1 (after err "jumps") == [read f + read b]
      [] -> not ("fuse" `isInfixOf` vt)
      _ -> False
    -- what must be equal: exit status, stdout, and stderr without the lines
    -- about the records' storage and without the peak RSS
    norm (ec, out, err) = (ec, out, [ unwords (filter (\w -> take 12 w /= "peak_rss_kb=") (words l))
                                    | l <- err, take 9 l /= "jumpstats", take 10 l /= "jumpwrites", take 11 l /= "fused jumps" ])
    kv err key = [ read (drop 1 v) :: Int | w <- concatMap words err, let (key', v) = break (== '=') w, key' == key ]
    after err w = let xs = concatMap words err in [ read x :: Int | (a, x) <- zip xs (drop 1 xs), a == w ]
    -- the C preprocessed (no line markers): compared as text
    preprocess base flags = do
      (ec, out, cerr) <- readProcessWithExitCode "cc" (["-E", "-P"] ++ flags ++ [base ++ ".c"]) ""
      pure (if ec == ExitSuccess then Right (ExitSuccess, unwords (words out), [] :: [String]) else Left ("C preprocessing failed: " ++ take 2000 cerr))
    runC base flags = do
      (ec, _, cerr) <- readProcessWithExitCode "cc" (flags ++ ["-o", base, base ++ ".c"]) ""
      case ec of
        ExitSuccess -> do
          (ec', out, err) <- readProcessWithExitCode base [] ""
          removeFile base
          pure (Right (ec', out, lines err))
        _ -> pure (Left ("C compile failed (" ++ unwords flags ++ "): " ++ take 2000 cerr))

-- | Random programs whose leaping run pops m, i or an s stack below the
-- heights its top record saved, so the undo log of --opt=heights is used
-- (about 2% of the generator's programs). Fixed seeds, as in 5d.
undoPrograms :: Options -> Config -> Int -> [Term]
undoPrograms o cfg n = take n
  [ t | k <- [1 ..], let t = unGen genProgram (mkQCGen k) (k `mod` 40)
      , Right v <- [evalNat t], v <= 1000
      , let net = compileOpts o t
      , Right _ <- [runJump cfg 200000 net]
      , pastHeights (walkJump cfg 200000 net) ]
  where
    pastHeights (s :> rest) = maybe False (below (jtToken s)) (safeHead (jtRecords s)) || pastHeights rest
    pastHeights (Halt _) = False
    below tok r = length (tokM tok) < length (recM r) || length (tokI tok) < length (recI r)
               || or [ length (IM.findWithDefault [] j (tokS tok)) < length v | (j, v) <- IM.toList (recS r) ]
    safeHead xs = case xs of x : _ -> Just x; [] -> Nothing

-- | The examples/ files small enough for 5e: every option and configuration
-- of each runs in well under a second. two4 is church16 (2^16): without
-- the shared question its records nest 65,535 deep and the undo log holds
-- 131,070 entries.
optExampleFiles :: [String]
optExampleFiles = ["add", "mult", "pairs", "succ3", "iter-add", "ack2-3", "ack3-2", "ack3-3", "two4", "empty"]

-- 6. Naive closure compiler ---------------------------------------------------

-- | Is there a C compiler called cc?
haveCC :: IO Bool
haveCC = do
  r <- try (readProcessWithExitCode "cc" ["--version"] "") :: IO (Either IOException (ExitCode, String, String))
  pure (case r of Right (ExitSuccess, _, _) -> True; _ -> False)

-- | Compile the programs into one C file with the naive closure compiler,
-- run it, and return one output line per program.
runNaiveBatchWith :: [String] -> String -> [Term] -> IO (Either String [String])
runNaiveBatchWith flags tag ts = do
  tmp <- getTemporaryDirectory
  let cfile = tmp ++ "/linsyst-naive-" ++ tag ++ ".c"
      exe = tmp ++ "/linsyst-naive-" ++ tag
  writeFile cfile (emitNaiveBatch tag ts)
  (ec, _, err) <- readProcessWithExitCode "cc" (["-O1"] ++ flags ++ ["-o", exe, cfile]) ""
  removeFile cfile
  case ec of
    ExitSuccess -> do
      (ec', out, err') <- readProcessWithExitCode exe [] ""
      removeFile exe
      pure (if ec' == ExitSuccess then Right (lines out) else Left ("run failed: " ++ err'))
    _ -> pure (Left ("C compile failed: " ++ take 2000 err))

naiveTests :: Failures -> IO ()
naiveTests ref = do
  putStrLn "Naive closure compiler agrees with the evaluator"
  ok <- haveCC
  if not ok then putStrLn "  skip  no C compiler (cc) found" else do
    -- every example file, and the example list
    files <- sort . filter (".lst" `isSuffixOf`) <$> listDirectory "examples"
    fromFiles <- forM files $ \f -> do
      src <- readFile ("examples/" ++ f)
      pure (f, either error id (parseProgram f src))
    let progs = fromFiles ++ [ (src, prog (defs ++ src)) | (src, _) <- exampleList ]
    batch "examples" progs
    batchWith ["-DALLOCSTATS"] "examples, -DALLOCSTATS" progs
    -- random programs from the QuickCheck generator, small to large; keep the
    -- ones the evaluator finishes with a modest result
    ts <- mapM (\n -> generate (resize n genProgram)) (take 600 (cycle [0 .. 72]))
    let keep = [ (pretty t, t) | t <- ts, Right v <- [evalNat t], v <= 1000000 ]
    batch "random" keep
  where
    batch = batchWith []
    batchWith flags tag progs = do
      r <- runNaiveBatchWith flags (filter (/= ' ') (takeWhile (/= ',') tag)) (map snd progs)
      case r of
        Left e -> expect ref (tag ++ ": " ++ e) False
        Right outs -> do
          let bad = [ (name, show v, o) | ((name, t), o) <- zip progs (outs ++ repeat "<missing>")
                                        , Right v <- [evalNat t], show v /= o ]
          expect ref (tag ++ ": " ++ show (length progs) ++ " programs") (null bad)
          forM_ (take 3 (sortOn (\(n, _, _) -> length n) bad)) $ \(n, want, got) ->
            putStrLn ("        " ++ n ++ "\n          evaluator " ++ want ++ ", naive C " ++ got)

main :: IO ()
main = do
  printOnly <- lookupEnv "GOLDEN_PRINT"
  when (isJust printOnly) (printGolden >> exitSuccess)
  ref <- newIORef 0
  -- SPEC_SECTION=cCodeOpts (say) runs that one section and no QuickCheck
  section <- lookupEnv "SPEC_SECTION"
  let sections = [ ("paperTraces", paperTraces), ("examples", examples), ("jumpExamples", jumpExamples)
                 , ("goldenTests", goldenTests), ("paperNets", paperNets), ("rejections", rejections)
                 , ("cMemStats", cMemStats), ("cWriteStats", cWriteStats), ("cJump", cJump)
                 , ("cRandom", cRandom), ("cCodeOpts", cCodeOpts), ("naiveTests", naiveTests) ]
  case section of
    Just name -> do
      maybe (die ("SPEC_SECTION: no section " ++ name)) ($ ref) (lookup name sections)
      fails <- readIORef ref
      if fails == 0 then putStrLn "Section passed." else putStrLn (show fails ++ " failure(s).") >> exitFailure
      exitSuccess
    Nothing -> mapM_ (($ ref) . snd) sections
  putStrLn "QuickCheck"
  let args = stdArgs { maxSuccess = 1000, maxDiscardRatio = 20 }
  r0 <- quickCheckWithResult args prop_generatorWellTyped
  rs <- fmap concat $ forM variants $ \(tag, o, cfg) -> do
    putStrLn ("machine agrees with the evaluator" ++ tag)
    a <- quickCheckWithResult args (machineAgreesWith o cfg)
    putStrLn ("every run reverses" ++ tag)
    b <- quickCheckWithResult args (reversibleWith o cfg)
    putStrLn ("the jump machine agrees, and its count with the answer journeys" ++ tag)
    c <- quickCheckWithResult args (prop_jump o cfg)
    pure [a, b, c]
  fails <- readIORef ref
  let qcFails = length [ () | r <- r0 : rs, not (isSuccess r) ]
  if fails + qcFails == 0
    then putStrLn "All tests passed."
    else putStrLn (show (fails + qcFails) ++ " failure(s).") >> exitFailure
