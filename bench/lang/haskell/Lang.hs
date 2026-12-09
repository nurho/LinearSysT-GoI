{-# LANGUAGE BangPatterns, CPP #-}
-- | The benchmark programs in Haskell (bench/lang, version "haskell").
--
-- > lang ack M N                Ackermann's function, by ordinary recursion
-- > lang church K               2^K by Church numerals (K = 16 .. 24)
-- > lang store-list BYTES K     store vs stream, see below
-- > lang store-uarray BYTES K
-- > lang store-vector BYTES K   (only if built with -DHAVE_VECTOR)
-- > lang stream BYTES K
-- > lang store BYTES K          = store-list, the idiomatic one
-- > lang empty                  nothing: start up, print 0, exit
--
-- Build: ghc -O2 -rtsopts [-DHAVE_VECTOR] Lang.hs -o lang. The result is
-- printed and the program exits. With STEADY=SECONDS the computation is
-- repeated for that long, after WARMUP seconds that are not timed, and one
-- line is printed: result=R reps=N seconds=S warmup=W t_start=T0 t_end=T1
-- (CLOCK_MONOTONIC seconds, GHC.Clock, as in bench/pi-memory).
--
-- Deep recursion needs no special stack: GHC's stack lives on the heap and
-- grows on demand (its default limit is 80% of physical memory).
module Main (main) where

import Control.Exception (evaluate)
import Data.List (foldl')
import Data.Word (Word64)
import GHC.Clock (getMonotonicTime)
import System.Environment (getArgs, lookupEnv)
import System.Exit (die)
import Text.Printf (printf)
import qualified Data.Array.Unboxed as U
#ifdef HAVE_VECTOR
import qualified Data.Vector.Unboxed as V
#endif

-- Ackermann -------------------------------------------------------------------

ack :: Word64 -> Word64 -> Word64
ack 0 n = n + 1
ack m 0 = ack (m - 1) 1
ack m n = ack (m - 1) (ack m (n - 1))

-- Church numerals ---------------------------------------------------------------
--
-- Closures are GHC's own: a numeral applied to f is a heap-allocated
-- function closure (or partial application) capturing f. A numeral applies
-- f n times, strictly, as iter does. A numeral applied to a numeral is
-- exponentiation (m n = n^m) and mul multiplies; the expressions are those of
-- examples/churchK.lst. The base is read from the command line, so GHC
-- cannot compute the answer at compile time.

numeral :: Int -> (a -> a) -> a -> a
numeral k f = go k
  where
    go 0 !x = x
    go i !x = go (i - 1) (f x)
{-# NOINLINE numeral #-}

two, three :: (a -> a) -> a -> a
two = numeral 2
three = numeral 3

mul :: (b -> c -> d) -> (a -> b) -> a -> c -> d
mul m n f x = m (n f) x

church :: Int -> Int -> Int
church k z = case k of
  16 -> two4 s z
  17 -> mul two4 two s z
  18 -> mul two4 (two two) s z
  19 -> mul two4 (three two) s z
  20 -> mul two4 (two two two) s z
  21 -> mul two4 (mul (two two two) two) s z
  22 -> mul two4 (three (two two)) s z
  23 -> mul two4 (mul (three (two two)) two) s z
  24 -> mul two4 (two (two (two two))) s z
  _  -> error "church K: K must be 16 .. 24"
  where
    two4 :: (Int -> Int) -> Int -> Int
    two4 = two two two two
    s = (+ 1)

-- Store vs stream ---------------------------------------------------------------
--
-- n = BYTES / 8 values f i k (k dependent multiply-adds modulo 2^64, as
-- bench/pi-memory/memtest.c), summed modulo 2^64.
--
--   store-list    the idiomatic intermediate: the list is built in full
--                 (forced to its end) before it is summed
--   store-uarray  an unboxed array (Data.Array.Unboxed), 8 bytes a value
--   store-vector  an unboxed vector (Data.Vector.Unboxed)
--   stream        foldl' (+) 0 (map f [0 .. n-1]): fuses into one loop
--
-- +RTS -s shows which did what: stream allocates almost nothing, the
-- stores allocate the list (about 40 bytes a value) or the array.

mM :: Word64
mM = 0x9E3779B97F4A7C15

f :: Word64 -> Word64 -> Word64
f i k = go 0 i
  where
    go !j !x | j == k = x
             | otherwise = go (j + 1) (x * mM + j)

storeList, storeUArray, stream :: Word64 -> Word64 -> IO Word64
storeList n k = do
  let xs = map (`f` k) [0 .. n - 1]
  _ <- evaluate (length xs)         -- the whole list now exists
  evaluate (foldl' (+) 0 xs)
storeUArray n k = do
  a <- evaluate (U.listArray (0, n - 1) (map (`f` k) [0 .. n - 1]) :: U.UArray Word64 Word64)
  evaluate (foldl' (+) 0 (U.elems a))
stream n k = evaluate (foldl' (+) 0 (map (`f` k) [0 .. n - 1]))

#ifdef HAVE_VECTOR
storeVector :: Word64 -> Word64 -> IO Word64
storeVector n k = do
  v <- evaluate (V.generate (fromIntegral n) (\i -> f (fromIntegral i) k))
  evaluate (V.foldl' (+) 0 v)
#endif

-- Driver --------------------------------------------------------------------------

-- | One computation. @rep@ is the repeat number: z is 0, but GHC cannot know
-- it, so it can neither compute the answer at compile time nor share one
-- repeat's result with the next.
once :: Int -> [String] -> IO Word64
once rep args = case args of
  ["ack", m, n] -> evaluate (ack (read m) (read n + fromIntegral z))
  ["church", k] -> fromIntegral <$> evaluate (church (read k) z)
  ["store", b, k] -> storeList (bytes b) (read k)
  ["store-list", b, k] -> storeList (bytes b) (read k)
  ["store-uarray", b, k] -> storeUArray (bytes b) (read k)
#ifdef HAVE_VECTOR
  ["store-vector", b, k] -> storeVector (bytes b) (read k)
#endif
  ["stream", b, k] -> stream (bytes b) (read k)
  ["empty"] -> pure 0
  _ -> die "usage: lang ack M N | church K | store[-list|-uarray|-vector] BYTES K | stream BYTES K | empty"
  where
    z = if rep < 0 then 1 else 0 :: Int
    bytes b = read b `div` 8 + fromIntegral z

main :: IO ()
main = do
  args <- getArgs
  steady <- lookupEnv "STEADY"
  case steady of
    Nothing -> once 0 args >>= print
    Just s -> do
      warm <- maybe 0 read <$> lookupEnv "WARMUP" :: IO Double
      tw <- getMonotonicTime
      let warmup !i = do
            _ <- once i args
            t <- getMonotonicTime
            if t - tw < warm then warmup (i + 1) else pure ()
      if warm > 0 then warmup (0 :: Int) else pure ()
      t0 <- getMonotonicTime
      let secs = read s :: Double
          loop !reps = do
            r <- once reps args
            t <- getMonotonicTime
            if t - t0 < secs then loop (reps + 1) else pure (r, reps + 1, t)
      (r, reps, t1) <- loop (0 :: Int)
      printf "result=%d reps=%d seconds=%.6f warmup=%.3f t_start=%.6f t_end=%.6f\n"
        r reps (t1 - t0) warm t0 t1
