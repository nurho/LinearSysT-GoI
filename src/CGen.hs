-- | Compile a network to C (Mackie 2017, §5, pp. 10–11: "the network is
-- the program"; the table of results on p. 11).
--
-- Where it sits: the last stage of the pipeline. It takes the 'Net' that
-- "Net" built and writes a C program that runs the same token machine as
-- "Machine.Rules" (the reversible machine) or, with @-DJUMP@, as
-- "Machine.Leap" (the leaping machine). The C text that does not depend
-- on the network (the stacks, macros, statistics and @main@) is in
-- "CGen.Runtime". test/Spec.hs compiles the C and checks its results and
-- statistics against the Haskell machine; @linsyst c@ writes it.
--
-- = Layout: one block per port
--
-- Every (node, arrival port) becomes a labelled block, @n<node>_<port>:@,
-- that applies the node's rule for a token arriving there and jumps
-- (@goto@) to the label at the other end of the edge it leaves by. Edges
-- are therefore just jump targets, and a jump of the machine is one goto.
-- There is no loop and no dispatch on the node kind: the network is
-- compiled away, and the run-time state is the token: four small stacks.
-- The root's port is the label @done@, where the final token is checked.
--
-- The blocks do not check everything the Haskell rules check (for example
-- that the count a known-base t node drops is its own, or that the top of
-- i is a pair where a counter expects one); the Haskell machine is the
-- reference, and a checked program never needs these checks. Overflow of
-- every stack, and underflow of m and of s, are caught.
--
-- An entry of i is two words, @ITA@ and @ITB@ (c₁ and c₂ of a pair); a
-- bare count n has @ITA = n@ and @ITB = NOPAIR@. The counters' rules are
-- written in these terms: z makes (0, n) by @ITB = ITA; ITA = 0@, and z′*
-- turns (n, 0) back into the bare count by @ITB = NOPAIR@.
--
-- Compile-time options for the generated C:
--
-- * @-DCOUNT@      count jumps and stack heights (off for energy runs).
-- * @-DREPEAT=n@   run the program n times (for measuring short programs).
-- * @-DSHARE_SUCC@  S reuses the question of its result for its argument
--                   instead of pushing a new ∗ (Mackie, Section 5). Still
--                   deterministic and reversible; the data stack stays small.
-- * @-DMEMSTATS@   track the size of the token after every step and print
--                   its peaks (and the peak RSS) to stderr at exit; see
--                   'runtime'. Off, the generated code is unchanged.
-- * @-DSTACKSPLIT@ (with MEMSTATS) also print the peak height of i on its
--                   own (entries), and the peak of each t node's s stack and
--                   of all of them together (entries and words).
-- * @-DWRITESTATS@  count every write to the token and print the totals at
--                   exit; see 'runtime'.
-- * @-DSCAP_WORDS=n@ (with MEMSTATS) stop when the s stacks hold more than n
--                   words: print the peaks so far with @capped=1@, exit 3.
-- * @-DJUMP@      the leaping machine (Mackie 1995, Section 5; see
--                   'Machine.runJump', "CGen.Runtime" and docs/jump.md): m,
--                   i and s become persistent linked stacks, each in its own
--                   arena, a question pushes a return record holding a
--                   pointer to each, and an answer pops it and leaps back
--                   (a computed goto). With @-DCOUNT@ it also prints the
--                   leaps ("answer jumps") and the peak number of records, with
--                   @-DMEMSTATS@ the peak records and arena bytes, and with
--                   @-DWRITESTATS@ the bytes written to the arena and to the
--                   record stack. @-DARENA@ (bytes of address space per arena, reserved
--                   with mmap at the start and not committed; default 2³⁰)
--                   and @-DRMAX@ (records, default 2¹⁷) size them. Not with
--                   @-DSTACKSPLIT@.
-- * @-DULMAX=n@    with @--opt=heights@ and @-DJUMP@: undo-log entries
--                   (default 2²²); see 'CodeOpts' and "CGen.Runtime"'s 'Stacks'.
-- * @-DSTEADY@     with STEADY=SECONDS in the environment, repeat the
--                   program for that long (after WARMUP seconds, default 0,
--                   that are not timed) and print one line
--                   @result=R reps=N seconds=S warmup=W t_start=T0 t_end=T1@
--                   (CLOCK_MONOTONIC seconds), as the bench/lang programs do.
-- * @-DMMAX@, @-DIMAX@  sizes of m and i in entries (default 4096);
--   @-DSMAX@ the size of each t node's own stack (default 2¹⁶ per t node);
--   @-DDMAX@ the size of d (default 2¹⁷: without @-DSHARE_SUCC@ every S
--   pushes a question, and two4 needs 65538). Pages of these static arrays
--   that are never touched are not resident, so large sizes cost address
--   space, not memory. An overflow names the -D to raise.
module CGen
  ( emitC
  , CodeOpts (..)
  , defaultCodeOpts
  , parseCodeOpts
  , emitCWith
  ) where

import qualified Data.IntMap.Strict as IM
import CGen.Runtime
import Net

-- | Code-generation options (@linsyst c --opt=heights,regs,guard,fuse@).
-- They change only the leaping machine's C (@-DJUMP@): its results, jump
-- counts and statistics stay those of the default, which test/Spec.hs
-- checks. With the default options the C is exactly 'emitC''s. The last
-- three need heights; see "CGen.Runtime"'s 'Stacks'.
data CodeOpts = CodeOpts
  { coHeights :: Bool  -- ^ arrays, heights in records, an undo log
  , coRegs    :: Bool  -- ^ the token's counters and tops in locals
  , coGuard   :: Bool  -- ^ guard pages instead of the overflow checks of m, i, d and s
  , coFuse    :: Bool  -- ^ a multiplexer's push and the pop at the next multiplexer, fused
  } deriving (Eq, Show)

defaultCodeOpts :: CodeOpts
defaultCodeOpts = CodeOpts False False False False

-- | Read a comma-separated list of options, e.g. @heights,regs@.
parseCodeOpts :: String -> Either String CodeOpts
parseCodeOpts str = do
  os <- mapM one (splitComma str)
  let o = foldr ($) defaultCodeOpts os
  case [ w | (w, True) <- [("regs", coRegs o), ("guard", coGuard o), ("fuse", coFuse o)], not (coHeights o) ] of
    w : _ -> Left ("--opt=" ++ w ++ " needs heights: --opt=heights," ++ w)
    [] -> pure o
  where
    one "heights" = Right (\o -> o { coHeights = True })
    one "regs"    = Right (\o -> o { coRegs = True })
    one "guard"   = Right (\o -> o { coGuard = True })
    one "fuse"    = Right (\o -> o { coFuse = True })
    one w         = Left ("unknown code option " ++ show w ++ " (known: heights, regs, guard, fuse)")
    splitComma xs = case break (== ',') xs of
      (w, []) -> [w]
      (w, _ : rest) -> w : splitComma rest

stacksOf :: CodeOpts -> Stacks
stacksOf o
  | coHeights o = Heights { hRegs = coRegs o, hGuard = coGuard o, hFuse = coFuse o }
  | otherwise = Persistent

-- | The C label of a port: @n<node>_<port>@, or @done@ for the root.
label :: Port -> String
label (0, _) = "done"
label (n, p) = "n" ++ show n ++ "_" ++ show p

-- | Leave node n by port p: count the jump ('TICK', the statistics of
-- @-DCOUNT@ and @-DMEMSTATS@) and go to the other end of the edge.
jump :: Net -> Int -> Int -> String
jump net n p = "{ TICK(); goto " ++ label (target net (n, p)) ++ "; }"

-- | The whole C program for a network; the comment (the source program) is
-- put at the top. @run_once@ starts the question at the root, holds every
-- node's blocks, and ends at @done@. Its first goto, from the root, is
-- counted as a jump, so the C's jump count is the Haskell's plus one.
emitC :: String -> Net -> String
emitC = emitCWith defaultCodeOpts

-- | 'emitC' with code-generation options.
emitCWith :: CodeOpts -> String -> Net -> String
emitCWith co comment net = unlines $
  [ "/* Generated by LinearSysT-GoI from:"
  , "     " ++ concatMap (\c -> if c == '\n' then "\n     " else [c]) comment
  , "*/"
  , runtimeWith st (max 1 (netTags net))
  , "static long long run_once(void) {" ] ++
  [ l | regs, l <- ["#ifdef JUMP", "  JLOCALS;", "#endif"] ] ++
  [ "  reset();"
  , "  DPUSH(Q);"
  , "#ifdef JUMP"
  , "  ASK(done);"
  , "#endif"
  , "  " ++ jump net 0 0
  ] ++ concatMap (block fuse net) (IM.toList (netNodes net)) ++
  [ "done:"
  , "  if (dp != 1 || mp != 0 || ip != 0 || DTOP == Q) fail(\"malformed final token\");"
  , "#ifdef JUMP" ] ++
  (if st == Persistent then
  [ "  if (mtop || itop || rp != 0) fail(\"malformed final token\");"
  , "  for (int t = 0; t < NTAGS; t++) if (stop->h[t]) fail(\"malformed final token: s is not empty\");" ]
  else
  [ "  if (rp != 0) fail(\"malformed final token\");"
  , "  for (int t = 0; t < NTAGS; t++) if (sp[t] != 0) fail(\"malformed final token: s is not empty\");" ]) ++
  [ "#else"
  , "  for (int t = 0; t < NTAGS; t++) if (sp[t] != 0) fail(\"malformed final token: s is not empty\");"
  , "#endif"
  , "  return DTOP;"
  , "}"
  , ""
  , mainCWith st
  ]
  where
    st = stacksOf co
    (regs, fuse) = case st of
      Heights { hRegs = r, hFuse = f } -> (r, f)
      Persistent -> (False, False)

-- | The blocks of one node, one per port, each named after the rules it
-- applies (see "Machine.Rules" for the rules). @ASK(lbl)@ pushes a record
-- whose answer resumes at @lbl@, and @ANSWER()@ leaps; both exist only
-- with @-DJUMP@, at the same places as in "Machine.Leap". The @W…@ macros
-- count writes (@-DWRITESTATS@); @IOWN@ copies a shared top of i before it
-- is changed (@-DJUMP@; nothing otherwise).
--
-- With @--opt=fuse@, a multiplexer's side port whose edge leads to a
-- multiplexer's principal port is fused with it: the entry the first pushes
-- the second pops at once, so the fused block (@-DJUMP@ only) does neither
-- and goes on to where the pop leads (FPUSHPOP still counts both jumps).
block :: Bool -> Net -> (Int, Kind) -> [String]
block fuse net (n, kind) = case kind of
  KRoot -> []
  -- n and n*; with -DJUMP a question's answer leaps at once.
  KNum k ->
    [ l 0 ++ " /* number " ++ show k ++ " */"
    , "#ifdef JUMP"
    , "  if (DTOP == Q) { DTOP = " ++ show k ++ "LL; WDU(1); ANSWER(); }"
    , "#endif"
    , "  if (DTOP == Q) DTOP = " ++ show k ++ "LL; else if (DTOP == " ++ show k ++ "LL) DTOP = Q; else fail(\"num\"); WDU(1);"
    , "  " ++ j 0 ]
  -- From the result side: s₁ (push ∗; with -DJUMP push a record first) or
  -- s₂* (k becomes ∗, k−1 above it). From the argument side: s₂ (pop, add
  -- 1; with -DJUMP leap) or s₁*. With -DSHARE_SUCC the §5 rules: the
  -- question passes unchanged (with -DJUMP S counts itself in the top
  -- record's ns), and an answer is decreased or increased by one.
  KSucc ->
    [ l 0 ++ " /* S, from the result side */"
    , "#if defined(SHARE_SUCC) && defined(JUMP)"
    , "  if (DTOP != Q) { DTOP--; WDU(1); } else recs[rp-1].ns++;"
    , "#elif defined(SHARE_SUCC)"
    , "  if (DTOP != Q) { DTOP--; WDU(1); }"
    , "#elif defined(JUMP)"
    , "  if (DTOP == Q) { ASK(" ++ label (n, 1) ++ "); DPUSH(Q); } else { long long v = DTOP; DTOP = Q; WDU(1); DPUSH(v - 1); }"
    , "#else"
    , "  if (DTOP == Q) { DPUSH(Q); } else { long long v = DTOP; DTOP = Q; WDU(1); DPUSH(v - 1); }"
    , "#endif"
    , "  " ++ j 1
    , l 1 ++ " /* S, from the argument side */"
    , "#ifdef SHARE_SUCC"
    , "  if (DTOP != Q) { DTOP++; WDU(1); }"
    , "#elif defined(JUMP)"
    , "  { long long v = DPOP(); if (v == Q) { /* s1*: drop the question */ } else { DTOP = v + 1; WDU(1); ANSWER(); } }"
    , "#else"
    , "  { long long v = DPOP(); if (v == Q) { /* s1*: drop the question */ } else { DTOP = v + 1; WDU(1); } }"
    , "#endif"
    , "  " ++ j 0 ]
  -- l*/r* at the principal port, l and r at the sides.
  KMux ->
    [ l 0 ++ " /* m, principal */"
    , "  if (MPOP() == L) " ++ j 1 ++ " else " ++ j 2
    ] ++ side 1 "L" ++ side 2 "R"
  -- i₁ (with -DJUMP a record first), i₂ or i₁* at the count port, i₂*.
  KIterI ->
    [ l 1 ++ " /* I, from the parent: ask for the count */"
    , "#ifdef JUMP"
    , "  ASK(" ++ label (n, 0) ++ ");"
    , "#endif"
    , "  DPUSH(Q); " ++ j 0
    , l 0 ++ " /* I, from the count term */"
    , "  if (DTOP != Q) { IPUSH(DPOP(), NOPAIR); " ++ j 2 ++ " }"
    , "  else { DPOP(); " ++ j 1 ++ " }"
    , l 2 ++ " /* I, from the counter: give the count back */"
    , "  DPUSH(ITA); IDROP(); " ++ j 0 ]
  -- z, s, and z* or s* at the principal port.
  KCnt ->
    [ l 1 ++ " /* c, z */"
    , "  IOWN(); ITB = ITA; ITA = 0; WIU(2); " ++ j 0
    , l 2 ++ " /* c, s */"
    , "  IOWN(); ITA++; WIU(1); " ++ j 0
    , l 0 ++ " /* c, principal */"
    , "  if (ITA == 0) { IOWN(); ITA = ITB; ITB = NOPAIR; WIU(1); " ++ j 1 ++ " }"
    , "  else { IOWN(); ITA--; WIU(1); " ++ j 2 ++ " }" ]
  -- s′, z′, and z′* or s′* at the principal port.
  KCnt' ->
    [ l 1 ++ " /* c', s' */"
    , "  IOWN(); ITB++; WIU(1); " ++ j 0
    , l 2 ++ " /* c', z' */"
    , "  IOWN(); ITB = 0; WIU(1); " ++ j 0
    , l 0 ++ " /* c', principal */"
    , "  if (ITB == 0) { IOWN(); ITB = NOPAIR; " ++ j 2 ++ " }"
    , "  else { IOWN(); ITB--; WIU(1); " ++ j 1 ++ " }" ]
  -- t_j and t_j*: move the top of i to s[j] and back.
  KTag t ->
    [ l 1 ++ " /* t" ++ show t ++ ", leaving the iterator */"
    , "  SPUSH(" ++ show t ++ "); " ++ j 0
    , l 0 ++ " /* t" ++ show t ++ ", entering the iterator */"
    , "  SPOP(" ++ show t ++ "); " ++ j 1 ]
  -- Known base (§5): drop the count, push it back.
  KTagK t k ->
    [ l 1 ++ " /* t" ++ show t ++ ", leaving the base of an iterator with known count " ++ show k ++ ": nothing saved */"
    , "  IDROP(); " ++ j 0
    , l 0 ++ " /* t" ++ show t ++ ", entering the base: the count is " ++ show k ++ " */"
    , "  IPUSH(" ++ show k ++ "LL, NOPAIR); " ++ j 1 ]
  where
    l p = label (n, p) ++ ":"
    j p = jump net n p
    side p x = case target net (n, 0) of
      (n', 0) | fuse, IM.lookup n' (netNodes net) == Just KMux ->
        [ l p ++ " /* m, " ++ x ++ ", fused with the principal port of node " ++ show n' ++ " */"
        , "#ifdef JUMP"
        , "  FPUSHPOP(" ++ x ++ "); goto " ++ label (target net (n', p)) ++ ";"
        , "#else"
        , "  MPUSH(" ++ x ++ "); " ++ j 0
        , "#endif" ]
      _ -> [ l p ++ " MPUSH(" ++ x ++ "); " ++ j 0 ]
