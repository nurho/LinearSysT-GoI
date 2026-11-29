-- | Command-line driver.
--
-- > linsyst check  FILE        type and linearity check, print the type
-- > linsyst eval   FILE        reference evaluator
-- > linsyst run    FILE        token machine (with stats), compared with eval
-- > linsyst back   FILE        run backwards from the answer to the question
-- > linsyst trace  FILE        print every step of the token
-- > linsyst net    FILE        print the network
-- > linsyst c      FILE [OUT]  compile to C (default OUT = FILE with .c)
-- > linsyst cnaive FILE [OUT]  compile to C with the naive closure compiler
--                              (default OUT = FILE with .naive.c)
--
-- @--troot@ anywhere in the arguments puts the t nodes on the root edges of
-- each iterator's step function and base instead of on their free-variable
-- edges (see "Net"); it affects run, back, trace, net and c.
module Main (main) where

import System.Environment (getArgs)
import System.Exit (exitFailure)
import System.FilePath (replaceExtension)
import System.IO (hPutStrLn, hSetEncoding, stderr, stdout, utf8)

import Check
import CGen
import CNaive
import Eval
import Machine
import Net
import Parser

fuel :: Int
fuel = 200000000

main :: IO ()
main = do
  hSetEncoding stdout utf8
  hSetEncoding stderr utf8
  args0 <- getArgs
  let pl = if "--troot" `elem` args0 then TRoot else TFree
      args = filter (/= "--troot") args0
  case args of
    [cmd, file]      -> go pl cmd file Nothing
    ["c", file, out] -> go pl "c" file (Just out)
    ["cnaive", file, out] -> go pl "cnaive" file (Just out)
    _                -> usage

usage :: IO ()
usage = die' "usage: linsyst [--troot] (check|eval|run|back|trace|net|c|cnaive) FILE [OUT]"

die' :: String -> IO a
die' msg = hPutStrLn stderr msg >> exitFailure

orDie :: Either String a -> IO a
orDie = either die' pure

go :: Placement -> String -> FilePath -> Maybe FilePath -> IO ()
go pl cmd file out = do
  src  <- readFile file
  term <- orDie (parseProgram file src)
  orDie (checkLinear term)
  ty   <- orDie (inferType term)
  let net = compileWith pl term
      needNat = orDie (checkProgram term)
  case cmd of
    "check" -> putStrLn ("ok : " ++ prettyType ty)
    "eval"  -> needNat >> orDie (evalNat term) >>= print
    "run"   -> do
      needNat
      (n, st) <- orDie (runNat fuel net)
      putStrLn ("result " ++ show n)
      putStrLn ("jumps " ++ show (stJumps st) ++ ", max m " ++ show (stMaxM st)
                ++ ", max i " ++ show (stMaxI st) ++ ", max d " ++ show (stMaxD st))
      putStrLn ("peak words: i " ++ show (stPeakIWords st) ++ ", s " ++ show (stPeakSWords st)
                ++ "; peak token " ++ show (stPeakBits st) ++ " bits ("
                ++ show ((stPeakBits st + 7) `div` 8) ++ " bytes)")
      ref <- orDie (evalNat term)
      if ref == n then putStrLn "agrees with the reference evaluator"
                  else die' ("DISAGREES with the reference evaluator: " ++ show ref)
    "back"  -> do
      needNat
      (n, _) <- orDie (runNat fuel net)
      (tok, _) <- orDie (runBackward fuel net n)
      putStrLn ("from answer " ++ show n ++ " the token returns as " ++ show tok)
    "trace" -> do
      needNat
      mapM_ (\((nd, p), k, tok) -> putStrLn (show nd ++ "." ++ show p ++ " " ++ show k ++ "  " ++ show tok))
            (traceRun fuel net)
    "net"   -> putStr (prettyNet net)
    "c"     -> do
      needNat
      let o = maybe (replaceExtension file "c") id out
      writeFile o (emitC src net)
      putStrLn ("wrote " ++ o)
    "cnaive" -> do
      needNat
      let o = maybe (replaceExtension file "naive.c") id out
      writeFile o (emitNaive src term)
      putStrLn ("wrote " ++ o)
    _       -> usage
