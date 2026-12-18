{-# LANGUAGE OverloadedStrings #-}
-- | Tests of the JSON export for the visualiser (docs/visualiser-design.md).
--
-- The exported text is decoded here with aeson, independently of the
-- encoder, into tokens, and replayed with strict checks: every element a
-- step says it pops must be the element on top. Then:
--
-- * replaying forwards gives, at every step, the machine's token: the
--   tokens of 'walk' / 'walkJump' and, for the reversible machine, of the
--   older 'traceRunWith' too;
-- * the footer's token, result and step count are the machine's ('runWith'
--   with 'stJumps'; 'runJump' with 'jsJumps');
-- * replaying backwards from the footer (undoing each delta; across an
--   answer jump, from the nearest snapshot) gives the same tokens in
--   reverse;
-- * the machine's own backward run ('walk' from the answer) visits the
--   same tokens in reverse, through the same ports;
-- * each jump step's 'rev' link names a reversible step with the same token
--   at the same port;
-- * the net export decodes to the same network, and every node's subterm
--   has a span whose text is that subterm.
module ExportSpec
  ( TraceCheck (..)
  , checkTraces
  , checkNet
  , exportedTokens
  ) where

import Control.Monad (forM_, unless, when, zipWithM_)
import Data.Aeson (Value (..), decode, encode)
import qualified Data.Aeson.Key as K
import qualified Data.Aeson.KeyMap as KM
import qualified Data.ByteString.Lazy.Char8 as BL
import qualified Data.IntMap.Strict as IM
import Data.List (nub)
import qualified Data.Map.Strict as M
import Data.Maybe (isJust)
import Data.Scientific (floatingOrInteger)
import qualified Data.Text as T
import qualified Data.Vector as V

import Export
import Machine
import Net
import Syntax

-- Decoding ----------------------------------------------------------------------

type Check = Either String

field :: K.Key -> Value -> Maybe Value
field k (Object o) = KM.lookup k o
field _ _ = Nothing

need :: K.Key -> Value -> Check Value
need k v = maybe (Left ("missing field " ++ K.toString k ++ " in " ++ take 200 (BL.unpack (encode v)))) Right (field k v)

int :: Value -> Check Integer
int (Number n) = either (const (Left ("not an integer: " ++ show n))) Right (floatingOrInteger n :: Either Double Integer)
int v = Left ("not a number: " ++ show v)

str :: Value -> Check T.Text
str (String t) = Right t
str v = Left ("not a string: " ++ show v)

list :: Value -> Check [Value]
list (Array a) = Right (V.toList a)
list v = Left ("not a list: " ++ show v)

port :: Value -> Check Port
port v = do
  xs <- list v >>= mapM int
  case xs of
    [a, b] -> Right (fromInteger a, fromInteger b)
    _ -> Left ("not a port: " ++ show v)

dir :: Value -> Check Dir
dir (String "L") = Right L
dir (String "R") = Right R
dir v = Left ("not a direction: " ++ show v)

ielem :: Value -> Check IElem
ielem v@(Number _) = INum <$> int v
ielem v = do
  xs <- list v >>= mapM int
  case xs of
    [a, b] -> Right (IPair a b)
    _ -> Left ("not an i element: " ++ show v)

delem :: Value -> Check DElem
delem (String "*") = Right Q
delem v = A <$> int v

stacks :: Value -> Check (IM.IntMap [IElem])
stacks (Object o) = IM.fromList <$> mapM one (KM.toList o)
  where one (k, v) = do
          st <- list v >>= mapM ielem
          Right (read (K.toString k), st)
stacks v = Left ("not an s: " ++ show v)

token :: Value -> Check Token
token v = Token <$> (need "m" v >>= list >>= mapM dir) <*> (need "i" v >>= list >>= mapM ielem)
                <*> (need "s" v >>= stacks) <*> (need "d" v >>= list >>= mapM delem)

-- | Empty s stacks are not part of a token's state.
norm :: Token -> Token
norm (Token m i s d) = Token m i (IM.filter (not . null) s) d

-- Replay ------------------------------------------------------------------------

-- | Apply (or, backwards, undo) one stack's change, checking the pops.
change :: Eq a => (Value -> Check a) -> Bool -> Value -> [a] -> Check [a]
change dec backwards v st = do
  po <- need "pop" v >>= list >>= mapM dec
  pu <- need "push" v >>= list >>= mapM dec
  let (off, on) = if backwards then (pu, po) else (po, pu)
  if take (length off) st == off then Right (on ++ drop (length off) st)
  else Left ("a delta pops " ++ show (length off) ++ " elements that are not on top")

applyDelta :: Bool -> Value -> Token -> Check Token
applyDelta bw dv (Token m i s d) = do
  m' <- maybe (Right m) (\v -> change dir bw v m) (field "m" dv)
  i' <- maybe (Right i) (\v -> change ielem bw v i) (field "i" dv)
  d' <- maybe (Right d) (\v -> change delem bw v d) (field "d" dv)
  s' <- case field "s" dv of
    Nothing -> Right s
    Just (Object o) -> foldr (\(k, v) acc -> do
                          s0 <- acc
                          let j = read (K.toString k)
                          st <- change ielem bw v (IM.findWithDefault [] j s0)
                          Right (IM.insert j st s0)) (Right s) (KM.toList o)
    Just v -> Left ("not an s delta: " ++ show v)
  Right (norm (Token m' i' s' d'))

-- | Replay a trace forwards from step 0; every snapshot is checked.
forwards :: [Value] -> Check [Token]
forwards [] = Left "no steps"
forwards (s0 : rest) = do
  t0 <- norm <$> (need "token" s0 >>= token)
  go [t0] t0 rest
  where
    go acc _ [] = Right (reverse acc)
    go acc prev (s : more) = do
      t <- case field "jump" s of
        Just _ -> norm <$> (need "token" s >>= token)
        Nothing -> do
          t <- need "delta" s >>= \dv -> applyDelta False dv prev
          case field "token" s of
            Just tv -> do
              snap <- norm <$> token tv
              unless (snap == t) (Left ("the snapshot at step " ++ show (length acc) ++ " is not the replayed token"))
            Nothing -> pure ()
          Right t
      go (t : acc) t more

-- | Replay backwards from the last token: undo each delta; before an
-- answer jump, replay forwards from the nearest snapshot (as the
-- visualiser does). Returns the tokens from the last step down to step 0.
backwards :: [Value] -> Token -> Check [Token]
backwards steps final = go (length steps - 1) final [final]
  where
    stepsV = V.fromList steps
    go 0 _ acc = Right (reverse acc)
    go k t acc = do
      let s = stepsV V.! k
      t' <- case field "jump" s of
        Nothing -> need "delta" s >>= \dv -> applyDelta True dv t
        Just _ -> tokenAt (k - 1)
      go (k - 1) t' (t' : acc)
    -- step 0, snapshots and answer jumps carry the whole token
    tokenAt k = do
      let j0 = last (filter (\j -> isJust (field "token" (stepsV V.! j))) [0 .. k])
      t0 <- norm <$> (need "token" (stepsV V.! j0) >>= token)
      foldl (\acc j -> acc >>= \t -> need "delta" (stepsV V.! j) >>= \dv -> applyDelta False dv t)
            (Right t0) [j0 + 1 .. k]

-- The checks --------------------------------------------------------------------

-- | What to check a program under.
data TraceCheck = TraceCheck
  { tcOpts     :: Options
  , tcConfig   :: Config
  , tcMaxSteps :: Int
  , tcFuel     :: Int
  }

-- | Encode a trace as the CLI prints it and decode it again.
roundTrip :: [Value] -> Check [Value]
roundTrip vs = mapM (\v -> maybe (Left "a line does not decode") Right (decode (encode v))) vs

split :: [Value] -> Check (Value, [Value], Value)
split (h : rest) | not (null rest) = Right (h, init rest, last rest)
split _ = Left "a trace needs a header, steps and a footer"

-- | Every check of both traces of a program. Returns "truncated" notes
-- (traces longer than the cap are checked up to the cap) or an error.
checkTraces :: TraceCheck -> Term -> Check [String]
checkTraces tc term = do
  let net = compileOpts (tcOpts tc) term
      cfg = tcConfig tc
      topts = defaultTraceOpts { toMaxSteps = tcMaxSteps tc, toFuel = tcFuel tc, toSnapshotEvery = 7 }
  -- the reversible machine
  (_, rsteps, rfoot) <- roundTrip (traceJSON topts cfg net) >>= split
  rtoks <- forwards rsteps
  let (wsteps, wend) = unwalk (walk cfg (tcFuel tc) net initialToken)
      wtoks = initialToken : map rsToken wsteps
  rend <- need "end" rfoot
  n <- need "steps" rfoot >>= int
  when (fromInteger n /= length rsteps - 1) (Left "the footer's step count is not the number of steps")
  zipWithM_ (\k (a, b) -> unless (a == norm b) (Left ("reversible: token " ++ show k ++ " differs from walk")))
            [0 :: Int ..] (zip rtoks wtoks)
  forM_ (zip3 [1 :: Int ..] (drop 1 rsteps) wsteps) $ \(k, sv, ws) -> do
    to <- need "to" sv >>= port
    nd <- need "node" sv >>= int
    unless (to == rsTo ws && fromInteger nd == rsNode ws) (Left ("reversible: step " ++ show k ++ " is at the wrong port"))
  notes1 <- case rend of
    String "truncated" -> Right ["reversible trace truncated at " ++ show n]
    String "root" -> do
      (tok, st) <- runWith cfg (tcFuel tc) net
      when (fromInteger n /= stJumps st) (Left "the step count is not stJumps")
      ft <- norm <$> (need "token" rfoot >>= token)
      unless (ft == norm tok && last rtoks == ft) (Left "the final token is not the machine's")
      unless (length wsteps == length rsteps - 1 && wend == Just (Right tok)) (Left "walk ends elsewhere")
      -- the older trace function agrees
      let old = [ norm t | (_, _, t) <- traceRunWith cfg (tcFuel tc) net ]
      unless (old == rtoks) (Left "the trace differs from traceRunWith")
      -- the replay backwards gives the same tokens in reverse
      back <- backwards rsteps ft
      unless (back == reverse rtoks) (Left "replaying backwards does not give the trace in reverse")
      -- the machine's own backward run visits them in reverse
      case tok of
        Token [] [] _ [A v] -> do
          let (bsteps, bend) = unwalk (walk cfg (tcFuel tc) net initialToken { tokD = [A v] })
              fwd = zip (drop 1 rsteps) wsteps
          unless (length bsteps == length wsteps) (Left "the backward run takes a different number of steps")
          unless (map (norm . rsToken) bsteps == drop 1 (reverse rtoks)) (Left "the backward run's tokens are not the trace in reverse")
          unless (and [ rsNode b == rsNode f && rsIn b == rsOut f && rsOut b == rsIn f
                      | (b, (_, f)) <- zip bsteps (reverse fwd) ]) (Left "the backward run goes through other ports")
          unless (fmap (fmap norm) bend == Just (Right (norm initialToken))) (Left "the backward run does not end at the question")
        _ -> Left "the run did not end with a single answer"
      Right []
    v -> Left ("reversible trace ended with " ++ show v ++ maybe "" (\m -> ": " ++ show m) (field "message" rfoot))
  -- the jump machine
  (jhead, jsteps, jfoot) <- roundTrip (jumpTraceJSON topts cfg net) >>= split
  jtoks <- forwards jsteps
  let (vsteps, vend) = unwalk (walkJump cfg (tcFuel tc) net)
      vtoks = initialToken : map jtToken vsteps
  zipWithM_ (\k (a, b) -> unless (a == norm b) (Left ("jump: token " ++ show k ++ " differs from walkJump")))
            [0 :: Int ..] (zip jtoks vtoks)
  jn <- need "steps" jfoot >>= int
  jend <- need "end" jfoot
  notes2 <- case jend of
    String "truncated" -> Right ["jump trace truncated at " ++ show jn]
    String "root" -> do
      (v, js) <- runJump cfg (tcFuel tc) net
      r <- need "result" jfoot >>= int
      when (fromInteger jn /= jsJumps js || r /= v) (Left "the jump trace's count or result is not runJump's")
      unless (length vsteps == length jsteps - 1 && vend == Just (Right v)) (Left "walkJump ends elsewhere")
      ft <- norm <$> (need "token" jfoot >>= token)
      back <- backwards jsteps ft
      unless (back == reverse jtoks) (Left "replaying the jump trace backwards does not give it in reverse")
      Right []
    v -> Left ("jump trace ended with " ++ show v)
  -- the links to the reversible machine: same port, same token
  _ <- need "linkBudget" jhead
  let rv = V.fromList (zip (rtoks) (Nothing : map (Just . rsTo) wsteps))
  forM_ (zip3 [0 :: Int ..] jsteps (Nothing : map (Just . jtTo) vsteps)) $ \(k, sv, to) ->
    case field "rev" sv of
      Just (Number x) -> do
        r <- fromInteger <$> int (Number x)
        when (r < V.length rv) $ do
          let (rt, rto) = rv V.! r
          unless (rt == jtoks !! k && rto == to) (Left ("jump step " ++ show k ++ " is linked to reversible step " ++ show r ++ ", which differs"))
      Just Null -> unless (jend == String "truncated" || rend == String "truncated")
                     (Left ("jump step " ++ show k ++ " has no link"))
      _ -> Left ("jump step " ++ show k ++ " has no rev field")
  Right (notes1 ++ notes2)

-- | An exported reversible trace, decoded and replayed: the port the token
-- arrives at after each step (step 0: the start) and the token.
exportedTokens :: Config -> Net -> Check [(Port, Token)]
exportedTokens cfg net = do
  (_, ss, _) <- roundTrip (traceJSON defaultTraceOpts cfg net) >>= split
  toks <- forwards ss
  tos <- mapM (\sv -> need "to" sv >>= port) ss
  Right (zip tos toks)

-- | The steps of a walk, and how it ended (Nothing if the steps go on).
unwalk :: Walk s r -> ([s], Maybe r)
unwalk (s :> rest) = let (ss, e) = unwalk rest in (s : ss, e)
unwalk (Halt r) = ([], Just r)

-- | The net export: same nodes, kinds and wires; spans for every node.
checkNet :: Options -> Term -> Check ()
checkNet o term = do
  v <- maybe (Left "the net does not decode") Right (decode (encode (netJSON "<test>" "" o term)))
  let (net, _) = compileInfo o term
  nodes <- need "nodes" v >>= list
  ks <- mapM kindOf nodes
  unless (IM.fromList ks == netNodes net) (Left "the nodes differ")
  es <- need "edges" v >>= list
  ws <- mapM (\e -> (,) <$> (need "a" e >>= port) <*> (need "b" e >>= port)) es
  let wires = M.fromList (concat [ [(a, b), (b, a)] | (a, b) <- ws ])
  unless (wires == netWires net) (Left "the wires differ")
  unless (length (nub (map fst ws ++ map snd ws)) == 2 * length ws) (Left "a port is on two edges")
  src <- need "source" v
  mainText <- T.unpack <$> (need "main" src >>= str)
  unless (mainText == pretty term) (Left "the printed term is not pretty's")
  spans <- need "spans" src
  forM_ nodes $ \nv -> do
    p <- need "path" nv >>= str
    let path = if T.null p then [] else map (read . T.unpack) (T.splitOn "." p)
    sp <- maybe (Left ("no span for path " ++ T.unpack p)) Right (field (K.fromText p) spans)
    (a, b) <- list sp >>= mapM int >>= \xs -> case xs of
      [x, y] -> Right (x, y)
      _ -> Left "a span is not two numbers"
    sub <- maybe (Left ("no subterm at " ++ T.unpack p)) Right (subtermAt path term)
    unless (take (fromInteger (b - a)) (drop (fromInteger a) mainText) == pretty sub)
      (Left ("the span of " ++ T.unpack p ++ " is not its subterm"))
  where
    kindOf nv = do
      i <- fromInteger <$> (need "id" nv >>= int)
      k <- need "kind" nv >>= str
      let num f = need f nv >>= int
          tag = fromInteger <$> num "tag"
      kind <- case k of
        "root" -> Right KRoot
        "num" -> KNum <$> num "n"
        "succ" -> Right KSucc
        "mux" -> Right KMux
        "iter" -> Right KIterI
        "cnt" -> Right KCnt
        "cnt2" -> Right KCnt'
        "tag" -> KTag <$> tag
        "tagk" -> KTagK <$> tag <*> num "n"
        _ -> Left ("unknown kind " ++ T.unpack k)
      Right (i, kind)
