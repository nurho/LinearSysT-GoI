-- | GHC baseline: the benchmark programs as ordinary Haskell functions, with
-- the same definitions as examples/*.lst.
--
--     ghc -O2 -rtsopts Church.hs -o church
--     ./church church20 +RTS -s        # result on stdout, GC stats on stderr
--     ./church ack 3 2 +RTS -s
--
-- The base value (0 in the .lst files) is read from the command line, so
-- GHC cannot compute the answer at compile time. GHC is free to optimise
-- everything else; that is the point of this baseline.
module Main (main) where

import System.Environment (getArgs)
import System.Exit (die)

-- | iter following the Rec rules: iter 0 f b = b, iter (n+1) f b = f (iter n f b).
-- Recursion, not a fold; the inner result is forced before f is applied.
iter :: Int -> (a -> a) -> a -> a
iter 0 _ b = b
iter n f b = f $! iter (n - 1) f b

two, three, twoe :: (a -> a) -> a -> a
two f x = iter 2 f x
three f x = iter 3 f x
twoe f x = iter 2 (\y -> f y) x

mul :: (b -> c -> d) -> (a -> b) -> a -> c -> d
mul m n f x = m (n f) x

ack :: Int -> Int -> Int
ack m n = iter m (\g u -> iter (u + 1) g 1) (+ 1) n

-- | The workloads, each applied to (\x. S x) and a base.
church :: String -> Maybe (Int -> Int)
church name = case name of
  "two4"        -> Just (two two two two s)
  "church16"    -> Just (two two two two s)
  "church17"    -> Just (mul (two two two two) two s)
  "church18"    -> Just (mul (two two two two) (two two) s)
  "church19"    -> Just (mul (two two two two) (three two) s)
  "church20"    -> Just (mul (two two two two) (two two two) s)
  "church21"    -> Just (mul (two two two two) (mul (two two two) two) s)
  "church22"    -> Just (mul (two two two two) (three (two two)) s)
  "churcheta16" -> Just (two two two twoe s)
  "churcheta17" -> Just (mul (two two two two) twoe s)
  "churcheta18" -> Just (mul (two two two two) (two twoe) s)
  "churcheta19" -> Just (mul (two two two two) (three twoe) s)
  "churcheta20" -> Just (mul (two two two two) (two two twoe) s)
  "churcheta21" -> Just (mul (two two two two) (mul (two two two) twoe) s)
  "churcheta22" -> Just (mul (two two two two) (three (two twoe)) s)
  _             -> Nothing
  where
    s :: Int -> Int
    s x = x + 1

main :: IO ()
main = do
  args <- getArgs
  case args of
    ["ack", m, n] -> print (ack (read m) (read n))
    [name]        -> run name 0
    [name, b]     -> run name (read b)
    _             -> die "usage: church WORKLOAD [BASE] | church ack M N"
  where
    run name b = maybe (die ("unknown workload " ++ name)) (\f -> print (f b)) (church name)
