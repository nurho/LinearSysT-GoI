-- | Command-line driver.
--
-- > linsyst check  FILE        type and linearity check, print the type
-- > linsyst eval   FILE        reference evaluator
-- > linsyst run    FILE        token machine (with stats), compared with eval
-- > linsyst back   FILE        run backwards from the answer to the question
-- > linsyst trace  FILE        print every step of the token
-- > linsyst trace  FILE --json the trace as JSON lines, for the visualiser
-- >                            (--jump: the jump machine; --max-steps N,
-- >                            default 200000; --snapshot-every N, default
-- >                            1000; --link-budget N, default 2000000)
-- > linsyst export-net FILE    the network as JSON, for the visualiser
-- > linsyst net    FILE        print the network
-- > linsyst c      FILE [OUT]  compile to C (default OUT = FILE with .c)
-- > linsyst cnaive FILE [OUT]  compile to C with the naive closure compiler
--                              (default OUT = FILE with .naive.c)
--
-- Options, anywhere in the arguments (see "Net" and "Machine"):
--
-- > --tpaper        t nodes on the root edges of each iterator's step and
-- >                 base, none on a closed one (the default; the paper)
-- > --troot         t nodes on every root edge, closed or not
-- > --tfree         t nodes on the free-variable edges of the step and base
-- > --per-iterator  one s stack per iterator (the paper's s), not per t node
-- > --no-known-base turn off the Section 5 known-base optimisation (on by
-- >                 default: a t node does not save a literal base count);
-- >                 --known-base is accepted and changes nothing
-- > --share         run/back/trace: S reuses its result's question (Section 5;
-- >                 the C backend's -DSHARE_SUCC)
-- > --jump          run: the answer→question jump (Mackie 1995, Section 5;
-- >                 the C backend's -DJUMP); also prints what the ordinary
-- >                 run's answer journeys cost
--
-- The network options affect run, back, trace, net, export-net and c.
-- The JSON formats are described in docs/visualiser-design.md.
module Main (main) where

import qualified Data.ByteString.Lazy.Char8 as BL
import Data.Aeson (encode)
import Data.Char (isDigit)
import System.Environment (getArgs)
import System.Exit (exitFailure)
import System.FilePath (replaceExtension)
import System.IO (hPutStrLn, hSetEncoding, stderr, stdout, utf8)

import Check
import CGen
import Export
import CNaive
import Eval
import Machine
import Net
import Parser
import Syntax (Term)

fuel :: Int
fuel = 200000000

main :: IO ()
main = do
  hSetEncoding stdout utf8
  hSetEncoding stderr utf8
  args0 <- getArgs
  let has f = f `elem` args0
      pl | has "--troot" = TRoot
         | has "--tfree" = TFree
         | otherwise     = TPaper
      opts = Options pl (has "--per-iterator") (not (has "--no-known-base"))
      cfg = Config (has "--share")
      flags = ["--tpaper", "--troot", "--tfree", "--per-iterator", "--known-base", "--no-known-base", "--share", "--jump", "--json"]
      valued = ["--max-steps", "--snapshot-every", "--link-budget"]
      jumpMode = has "--jump"
      dropValued (f : _ : rest) | f `elem` valued = dropValued rest
      dropValued (a : rest) = a : dropValued rest
      dropValued [] = []
      args = filter (`notElem` flags) (dropValued args0)
      value f d = case dropWhile (/= f) args0 of
        _ : v : _ | not (null v), all isDigit v -> read v
        _ -> d
      topts = defaultTraceOpts
        { toMaxSteps = value "--max-steps" (toMaxSteps defaultTraceOpts)
        , toSnapshotEvery = max 1 (value "--snapshot-every" (toSnapshotEvery defaultTraceOpts))
        , toLinkBudget = value "--link-budget" (toLinkBudget defaultTraceOpts) }
  case args of
    ["export-net", file] -> goExportNet opts file
    ["trace", file] | has "--json" -> goTraceJSON opts cfg topts jumpMode file
    ["run", file] | jumpMode -> goJump opts cfg file
    [cmd, file]      -> go opts cfg cmd file Nothing
    ["c", file, out] -> go opts cfg "c" file (Just out)
    ["cnaive", file, out] -> go opts cfg "cnaive" file (Just out)
    _                -> usage

usage :: IO ()
usage = die' (unlines
  [ "usage: linsyst [OPTIONS] (check|eval|run|back|trace|net|export-net|c|cnaive) FILE [OUT]"
  , "  trace FILE --json [--jump] [--max-steps N] [--snapshot-every N] [--link-budget N]"
  , "                                 the trace as JSON lines (for the visualiser)"
  , "  export-net FILE                the network as JSON (for the visualiser)"
  , "  --tpaper | --troot | --tfree   where the t nodes go (default --tpaper)"
  , "  --per-iterator                 one s stack per iterator (breaks two two)"
  , "  --no-known-base                save a literal base count too (the Section 5"
  , "                                 known-base optimisation is on by default)"
  , "  --share                        S shares its question (Section 5) in run/back/trace"
  , "  --jump                         run with the answer-to-question jump (Mackie 1995)" ])

-- | linsyst run --jump: the jump machine, compared with the evaluator and
-- with the ordinary run's answer journeys.
goJump :: Options -> Config -> FilePath -> IO ()
goJump opts cfg file = do
  src  <- readFile file
  term <- orDie (parseProgram file src)
  orDie (checkProgram term)
  let net = compileOpts opts term
  (n, js) <- orDie (runJump cfg fuel net)
  putStrLn ("result " ++ show n)
  putStrLn ("jumps " ++ show (jsJumps js) ++ " (" ++ show (jsJourneys js) ++ " answer jumps), max records "
            ++ show (jsMaxRecords js) ++ ", max m " ++ show (jsMaxM js) ++ ", max d " ++ show (jsMaxD js))
  putStrLn ("peak token " ++ show (jsPeakBits js) ++ " bits (" ++ show ((jsPeakBits js + 7) `div` 8)
            ++ " bytes), not counting the records")
  ref <- orDie (evalNat term)
  if ref == n then putStrLn "agrees with the reference evaluator"
              else die' ("DISAGREES with the reference evaluator: " ++ show ref)
  case answerJourneys cfg fuel net of
    Right (steps, nj, sj) -> do
      putStrLn ("ordinary run: " ++ show steps ++ " jumps, " ++ show nj ++ " answer journeys of "
                ++ show sj ++ " jumps in all")
      let want = steps - sj + nj
      if want == jsJumps js then putStrLn ("jumps = " ++ show steps ++ " - " ++ show sj ++ " + " ++ show nj)
                            else die' ("jump count " ++ show (jsJumps js) ++ " is not " ++ show want)
    Left e -> putStrLn ("ordinary run: " ++ e)

-- | Read, check and compile a program for the JSON commands; on an error,
-- print it as JSON and stop.
loadJSON :: Bool -> FilePath -> IO (String, Term)
loadJSON needNat file = do
  src <- readFile file
  term <- case parseProgram file src of
    Left e -> jsonDie "parse" e (position e)
    Right t -> pure t
  either (\e -> jsonDie "linearity" e Nothing) pure (checkLinear term)
  either (\e -> jsonDie "type" e Nothing) (const (pure ())) (inferType term)
  if needNat then either (\e -> jsonDie "not-nat" e Nothing) pure (checkProgram term) else pure ()
  pure (src, term)
  where
    -- megaparsec's message starts "FILE:LINE:COL:"
    position e = case reverse (splitOn ':' (takeWhile (/= '\n') e)) of
      _ : c : l : _ | all isDigit c, all isDigit l, not (null c), not (null l) -> Just (read l, read c)
      _ -> Nothing
    splitOn ch str = case break (== ch) str of
      (a, _ : rest) -> a : splitOn ch rest
      (a, []) -> [a]

jsonDie :: String -> String -> Maybe (Int, Int) -> IO a
jsonDie kind msg pos = BL.putStrLn (encode (errorJSON kind msg pos)) >> exitFailure

-- | linsyst export-net: the network as JSON.
goExportNet :: Options -> FilePath -> IO ()
goExportNet opts file = do
  (src, term) <- loadJSON False file
  BL.putStrLn (encode (netJSON file src opts term))

-- | linsyst trace --json: the trace as JSON lines.
goTraceJSON :: Options -> Config -> TraceOpts -> Bool -> FilePath -> IO ()
goTraceJSON opts cfg topts jump file = do
  (_, term) <- loadJSON True file
  let net = compileOpts opts term
  mapM_ (BL.putStrLn . encode) ((if jump then jumpTraceJSON else traceJSON) topts cfg net)

die' :: String -> IO a
die' msg = hPutStrLn stderr msg >> exitFailure

orDie :: Either String a -> IO a
orDie = either die' pure

go :: Options -> Config -> String -> FilePath -> Maybe FilePath -> IO ()
go opts cfg cmd file out = do
  src  <- readFile file
  term <- orDie (parseProgram file src)
  orDie (checkLinear term)
  ty   <- orDie (inferType term)
  let net = compileOpts opts term
      needNat = orDie (checkProgram term)
  case cmd of
    "check" -> putStrLn ("ok : " ++ prettyType ty)
    "eval"  -> needNat >> orDie (evalNat term) >>= print
    "run"   -> do
      needNat
      (n, st) <- orDie (runNatWith cfg fuel net)
      putStrLn ("result " ++ show n)
      putStrLn ("jumps " ++ show (stJumps st) ++ ", max m " ++ show (stMaxM st)
                ++ ", max i " ++ show (stMaxI st) ++ ", max d " ++ show (stMaxD st))
      putStrLn ("largest s stack " ++ show (stMaxSStack st) ++ " entries")
      putStrLn ("peak words: i " ++ show (stPeakIWords st) ++ ", s " ++ show (stPeakSWords st)
                ++ "; peak token " ++ show (stPeakBits st) ++ " bits ("
                ++ show ((stPeakBits st + 7) `div` 8) ++ " bytes)")
      ref <- orDie (evalNat term)
      if ref == n then putStrLn "agrees with the reference evaluator"
                  else die' ("DISAGREES with the reference evaluator: " ++ show ref)
    "back"  -> do
      needNat
      (n, _) <- orDie (runNatWith cfg fuel net)
      (tok, _) <- orDie (runBackwardWith cfg fuel net n)
      putStrLn ("from answer " ++ show n ++ " the token returns as " ++ show tok)
    "trace" -> do
      needNat
      mapM_ (\((nd, p), k, tok) -> putStrLn (show nd ++ "." ++ show p ++ " " ++ show k ++ "  " ++ show tok))
            (traceRunWith cfg fuel net)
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
