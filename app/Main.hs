-- | Command-line driver: reads a program, runs it through the pipeline
-- (Parser, Check, Net, then Machine, CGen or CNaive, with Eval as the
-- reference) and prints the result. The README's "How to read this
-- codebase" gives the reading order of the modules.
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
-- > --jump          run: the leaping machine (Mackie 1995, Section 5;
-- >                 the C backend's -DJUMP); also prints what the ordinary
-- >                 run's answer journeys cost
-- > --fuel N        run/back/trace: stop after N jumps (default 200000000)
-- > --opt=heights[,regs][,guard][,fuse]  c: code-generation options for
-- >                 the leaping machine's C (see "CGen"'s 'CodeOpts')
--
-- The network options affect run, back, trace, net and c. An option the
-- command does not use draws a warning on stderr; an unknown option, or
-- two placements at once, is an error.
--
-- Words: a jump is any move of the token along an edge, and a leap is the
-- leaping machine's shortcut from an answer to its question. The option
-- and the output keep their older names: @--jump@, and "answer jumps" for
-- the leaps.
module Main (main) where

import System.Environment (getArgs)
import System.Exit (exitFailure)
import System.FilePath (replaceExtension)
import Control.Monad (unless)
import System.IO (hPutStrLn, hSetEncoding, stderr, stdout, utf8)

import Check
import CGen
import CNaive
import Eval
import Machine
import Net
import Parser
import Syntax (Term)

defaultFuel :: Int
defaultFuel = 200000000

-- | The options, read from anywhere on the command line.
data Flags = Flags
  { flNet   :: Options   -- ^ the network: t-node placement, stacks, known base
  , flRules :: Config    -- ^ the S rules (--share)
  , flJump  :: Bool      -- ^ run the leaping machine (--jump)
  , flFuel  :: Int       -- ^ the most jumps a run may take (--fuel N)
  , flCode  :: CodeOpts  -- ^ c: code-generation options (--opt=heights,regs,guard,fuse)
  , flGiven :: [String]  -- ^ the options given, for the warnings
  }

networkFlags, placementFlags :: [String]
placementFlags = ["--tpaper", "--troot", "--tfree"]
networkFlags = placementFlags ++ ["--per-iterator", "--no-known-base"]

-- | Read the options out of the arguments; return them and the rest, or
-- say what is wrong with them.
parseArgs :: [String] -> Either String (Flags, [String])
parseArgs args0 = do
  (fuel, argsF) <- takeFuel args0
  (code, args1) <- takeOpt argsF
  let flags = networkFlags ++ ["--known-base", "--share", "--jump"]
      given = [ a | a <- args1, a `elem` flags ]
      has f = f `elem` given
      rest = filter (`notElem` flags) args1
  case [ a | a <- rest, take 2 a == "--" ] of
    a : _ -> Left ("unknown option " ++ a)
    [] -> pure ()
  case filter has placementFlags of
    p : q : _ -> Left (p ++ " and " ++ q ++ " both say where the t nodes go: choose one")
    _ -> pure ()
  let pl | has "--troot" = TRoot
         | has "--tfree" = TFree
         | otherwise     = TPaper
      opts = Options pl (has "--per-iterator") (not (has "--no-known-base"))
  pure (Flags opts (Config (has "--share")) (has "--jump") fuel code
              (given ++ [ "--fuel" | length argsF < length args0 ] ++ [ "--opt" | length args1 < length argsF ]), rest)
  where
    takeOpt as = case [ a | a <- as, take 6 a == "--opt=" ] of
      [] -> Right (defaultCodeOpts, as)
      [a] -> fmap (\o -> (o, filter (/= a) as)) (parseCodeOpts (drop 6 a))
      _ -> Left "--opt= is given twice: list the options once, e.g. --opt=heights,regs"
    takeFuel as = case break (== "--fuel") as of
      (_, []) -> Right (defaultFuel, as)
      (pre, _ : n : post) | [(k, "")] <- reads n, k > 0 ->
        fmap (\(_, rest) -> (k, pre ++ rest)) (takeFuelOnce (pre ++ post))
      _ -> Left "--fuel needs a positive number of jumps: --fuel N"
    takeFuelOnce as
      | "--fuel" `elem` as = Left "--fuel is given twice"
      | otherwise = Right (defaultFuel, as)

-- | Warn about each option the command does not use.
warnIgnored :: Flags -> String -> IO ()
warnIgnored fl cmd = mapM_ warn (flGiven fl)
  where
    uses o
      | o `elem` networkFlags = cmd `elem` ["run", "back", "trace", "net", "c"]
      | o == "--known-base" = True                 -- accepted, and does nothing anyway
      | o == "--share" = cmd `elem` ["run", "back", "trace"]
      | o == "--jump" = cmd == "run"
      | o == "--fuel" = cmd `elem` ["run", "back", "trace"]
      | o == "--opt" = cmd == "c"
      | otherwise = True
    hint o
      | cmd == "c" && o == "--share" = " (compile the C with -DSHARE_SUCC instead)"
      | cmd == "c" && o == "--jump" = " (compile the C with -DJUMP instead)"
      | otherwise = ""
    warn o = unless (uses o) $
      hPutStrLn stderr ("linsyst: " ++ o ++ " has no effect on " ++ cmd ++ hint o)

main :: IO ()
main = do
  hSetEncoding stdout utf8
  hSetEncoding stderr utf8
  parsed <- parseArgs <$> getArgs
  (fl, args) <- case parsed of
    Right r -> pure r
    Left e -> hPutStrLn stderr ("linsyst: " ++ e) >> usage
  case args of
    cmd : _ : _ -> warnIgnored fl cmd
    _ -> pure ()
  case args of
    ["run", file] | flJump fl -> load fl file >>= runLeaping fl
    [cmd, file]      -> load fl file >>= command fl cmd file Nothing
    ["c", file, out] -> load fl file >>= command fl "c" file (Just out)
    ["cnaive", file, out] -> load fl file >>= command fl "cnaive" file (Just out)
    _                -> usage

usage :: IO a
usage = die' (unlines
  [ "usage: linsyst [OPTIONS] (check|eval|run|back|trace|net|c|cnaive) FILE [OUT]"
  , "  --tpaper | --troot | --tfree   where the t nodes go (default --tpaper)"
  , "  --per-iterator                 one s stack per iterator, as in the paper (can get stuck)"
  , "  --no-known-base                save a literal base count too (the Section 5"
  , "                                 known-base optimisation is on by default)"
  , "  --share                        S shares its question (Section 5) in run/back/trace"
  , "  --jump                         run with the answer-to-question jump (Mackie 1995)"
  , "  --fuel N                       run/back/trace: stop after N jumps (default 200000000)"
  , "  --opt=heights[,regs][,guard][,fuse]"
  , "                                 c: code options for the leaping machine's C (-DJUMP):"
  , "                                 heights = arrays and an undo log instead of linked"
  , "                                 stacks; with it, regs = the token's tops in local"
  , "                                 variables, guard = guard pages instead of overflow"
  , "                                 checks, fuse = a multiplexer's push fused with the"
  , "                                 next multiplexer's pop" ])

die' :: String -> IO a
die' msg = hPutStrLn stderr msg >> exitFailure

orDie :: Either String a -> IO a
orDie = either die' pure

-- | A program read from a file and checked for linearity and types, with
-- its network.
data Program = Program
  { pSource :: String
  , pTerm   :: Term
  , pType   :: Type
  , pNet    :: Net
  }

load :: Flags -> FilePath -> IO Program
load fl file = do
  src  <- readFile file
  term <- orDie (parseProgram file src)
  orDie (checkLinear term)
  ty   <- orDie (inferType term)
  pure (Program src term ty (compileOpts (flNet fl) term))

-- | Stop unless the program has type N (every command but check and net).
needNat :: Program -> IO ()
needNat = orDie . checkNat . pType

-- | Stop unless the machine's result is the reference evaluator's.
agrees :: Program -> Integer -> IO ()
agrees prog n = do
  ref <- orDie (evalNat (pTerm prog))
  if ref == n then putStrLn "agrees with the reference evaluator"
              else die' ("DISAGREES with the reference evaluator: " ++ show ref)

-- | linsyst run --jump: the leaping machine, compared with the evaluator and
-- with the ordinary run's answer journeys.
runLeaping :: Flags -> Program -> IO ()
runLeaping fl prog = do
  needNat prog
  let cfg = flRules fl
      net = pNet prog
  (n, js) <- orDie (runJump cfg (flFuel fl) net)
  putStrLn ("result " ++ show n)
  putStrLn ("jumps " ++ show (jsJumps js) ++ " (" ++ show (jsJourneys js) ++ " answer jumps), max records "
            ++ show (jsMaxRecords js) ++ ", max m " ++ show (jsMaxM js) ++ ", max d " ++ show (jsMaxD js))
  putStrLn ("peak token " ++ show (jsPeakBits js) ++ " bits (" ++ show ((jsPeakBits js + 7) `div` 8)
            ++ " bytes), not counting the records")
  agrees prog n
  case answerJourneys cfg (flFuel fl) net of
    Right (steps, nj, sj) -> do
      putStrLn ("ordinary run: " ++ show steps ++ " jumps, " ++ show nj ++ " answer journeys of "
                ++ show sj ++ " jumps in all")
      let want = steps - sj + nj
      if want == jsJumps js then putStrLn ("jumps = " ++ show steps ++ " - " ++ show sj ++ " + " ++ show nj)
                            else die' ("jump count " ++ show (jsJumps js) ++ " is not " ++ show want)
    Left e -> putStrLn ("ordinary run: " ++ e)

-- | Every command but run --jump.
command :: Flags -> String -> FilePath -> Maybe FilePath -> Program -> IO ()
command fl cmd file out prog = case cmd of
  "check" -> putStrLn ("ok : " ++ prettyType (pType prog))
  "eval"  -> needNat prog >> orDie (evalNat (pTerm prog)) >>= print
  "run"   -> do
    needNat prog
    (n, st) <- orDie (runNatWith cfg (flFuel fl) net)
    putStrLn ("result " ++ show n)
    putStrLn ("jumps " ++ show (stJumps st) ++ ", max m " ++ show (stMaxM st)
              ++ ", max i " ++ show (stMaxI st) ++ ", max d " ++ show (stMaxD st))
    putStrLn ("largest s stack " ++ show (stMaxSStack st) ++ " entries")
    putStrLn ("peak words: i " ++ show (stPeakIWords st) ++ ", s " ++ show (stPeakSWords st)
              ++ "; peak token " ++ show (stPeakBits st) ++ " bits ("
              ++ show ((stPeakBits st + 7) `div` 8) ++ " bytes)")
    agrees prog n
  "back"  -> do
    needNat prog
    (n, _) <- orDie (runNatWith cfg (flFuel fl) net)
    (tok, _) <- orDie (runBackwardWith cfg (flFuel fl) net n)
    putStrLn ("from answer " ++ show n ++ " the token returns as " ++ show tok)
  "trace" -> do
    needNat prog
    let printAll (((nd, p), k, tok) :> rest) =
          putStrLn (show nd ++ "." ++ show p ++ " " ++ show k ++ "  " ++ show tok) >> printAll rest
        printAll (Halt end) = pure end
    end <- printAll (traceWalk cfg (flFuel fl) net)
    case end of
      Nothing -> pure ()
      Just e -> die' ("the trace stops before the root: " ++ e)
  "net"   -> putStr (prettyNet net)
  "c"     -> do
    needNat prog
    let o = maybe (replaceExtension file "c") id out
    writeFile o (emitCWith (flCode fl) (pSource prog) net)
    putStrLn ("wrote " ++ o)
  "cnaive" -> do
    needNat prog
    let o = maybe (replaceExtension file "naive.c") id out
    writeFile o (emitNaive (pSource prog) (pTerm prog))
    putStrLn ("wrote " ++ o)
  _       -> usage
  where
    cfg = flRules fl
    net = pNet prog
