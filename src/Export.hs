{-# LANGUAGE MagicHash #-}
{-# LANGUAGE OverloadedStrings #-}
-- | JSON export of networks and token traces, for the visualiser
-- (docs/visualiser-design.md, Section 5).
--
-- Nothing here decides what the machine does. A net comes from
-- 'compileInfo', a reversible trace from 'walk' (which 'run' folds over)
-- and a jump trace from 'walkJump' (which 'runJump' folds over). This
-- module only writes down what they produce.
--
-- * 'netJSON': the format @linsyst-net/1@.
-- * 'traceJSON', 'jumpTraceJSON': the format @linsyst-trace/1@, one JSON
--   value per line (NDJSON): a header, step 0 (the initial token), one line
--   per step, and a footer.
module Export
  ( netJSON
  , netDigest
  , TraceOpts (..)
  , defaultTraceOpts
  , traceJSON
  , jumpTraceJSON
  , tokenJSON
  , errorJSON
  , diffStack
  ) where

import Data.Aeson (Value (..), object, toJSON, (.=))
import qualified Data.Aeson.Key as K
import Data.Aeson.Types (Pair)
import Data.Bits (xor)
import Data.Char (ord)
import qualified Data.IntMap.Strict as IM
import Data.List (foldl', intercalate)
import qualified Data.Map.Strict as M
import Data.Maybe (fromMaybe)
import Data.Word (Word64)
import GHC.Exts (isTrue#, reallyUnsafePtrEquality#)
import Numeric (showHex)

import Machine
import Net
import Syntax

-- The net -------------------------------------------------------------------

-- | A digest of the network (FNV-1a, 64 bits, of 'prettyNet'), so that a
-- trace can be matched with the net it was made from.
netDigest :: Net -> String
netDigest net = let h = foldl' (\a c -> (a `xor` fromIntegral (ord c)) * 1099511628211)
                                (14695981039346656037 :: Word64) (prettyNet net)
                    x = showHex h ""
                in replicate (16 - length x) '0' ++ x

pathKey :: Path -> String
pathKey = intercalate "." . map show

-- | @linsyst-net/1@: the network of a term, with each node's ports and
-- their roles, where each node came from, and the printed term with the
-- character range of every subterm.
netJSON :: FilePath -> String -> Options -> Term -> Value
netJSON file src opts term = object
  [ "format" .= ("linsyst-net/1" :: String)
  , "options" .= object
      [ "placement" .= (case optPlacement opts of TPaper -> "tpaper"; TRoot -> "troot"; TFree -> "tfree" :: String)
      , "perIterator" .= optPerIterator opts
      , "knownBase" .= optKnownBase opts ]
  , "source" .= object
      [ "file" .= file
      , "text" .= src
      , "main" .= mainText
      , "spans" .= object [ K.fromString (pathKey p) .= [a, b] | (p, (a, b)) <- spans ] ]
  , "nodes" .= [ nodeJSON n k (IM.findWithDefault (NodeInfo [] "?" Nothing Nothing Nothing) n info)
               | (n, k) <- IM.toList (netNodes net) ]
  , "edges" .= [ object ["id" .= e, "a" .= p, "b" .= q] | (e, (p, q)) <- zip [0 :: Int ..] (edges net) ]
  , "iterators" .= [ iterJSON it | it <- [0 .. netIters net - 1] ]
  , "tags" .= netTags net
  , "digest" .= netDigest net
  ]
  where
    (net, info) = compileInfo opts term
    (mainText, spans) = prettySpans term
    iterJSON it =
      let mine = [ (n, IM.findWithDefault KRoot n (netNodes net), ni)
                 | (n, ni) <- IM.toList info, niIter ni == Just it ]
          one p = case [ n | (n, k, ni) <- mine, p k ni ] of
            n : _ -> toJSON n
            [] -> Null
          count = case [ niPath ni | (_, KIterI, ni) <- mine ] of
            path : _ | Just (Iter (Num c) _ _) <- subtermAt path term -> toJSON c
            _ -> Null
      in object
        [ "index" .= it
        , "I" .= one (\k _ -> k == KIterI)
        , "c" .= one (\k _ -> k == KCnt)
        , "c'" .= one (\k _ -> k == KCnt')
        , "apply" .= one (\k ni -> k == KMux && niTerm ni == "apply")
        , "tags" .= [ n | (n, _, ni) <- mine, niTerm ni == "tag" ]
        , "count" .= count ]
    nodeJSON n k ni = object $
      [ "id" .= n
      , "kind" .= kindName k
      , "label" .= label k ni
      , "term" .= niTerm ni
      , "path" .= pathKey (niPath ni)
      , "ports" .= [ object (["p" .= p, "role" .= r] ++ [ "name" .= nm | not (null nm) ]
                             ++ [ "principal" .= True | p == 0, k /= KRoot ])
                   | (p, (r, nm)) <- zip [0 :: Int ..] (ports k (niTerm ni)) ]
      ]
      ++ [ "iterator" .= it | Just it <- [niIter ni] ]
      ++ [ "side" .= sd | Just sd <- [niSide ni] ]
      ++ [ "var" .= v | Just v <- [niVar ni] ]
      ++ (case k of
            KNum v -> ["n" .= v]
            KTag j -> ["tag" .= j]
            KTagK j v -> ["tag" .= j, "n" .= v]
            _ -> [])
      ++ binders (subtermAt (niPath ni) term) (niTerm ni)
    binders (Just (Lam x _)) "lam" = ["binder" .= x]
    binders (Just (Let x y _ _)) "let" = ["binders" .= [x, y]]
    binders _ _ = []

-- | Each edge once, as (smaller port, larger port), in port order.
edges :: Net -> [(Port, Port)]
edges net = [ (p, q) | (p, q) <- M.toList (netWires net), p < q ]

edgeIds :: Net -> M.Map Port Int
edgeIds net = M.fromList (concat [ [(p, e), (q, e)] | (e, (p, q)) <- zip [0 ..] (edges net) ])

kindName :: Kind -> String
kindName k = case k of
  KRoot -> "root"; KNum _ -> "num"; KSucc -> "succ"; KMux -> "mux"; KIterI -> "iter"
  KCnt -> "cnt"; KCnt' -> "cnt2"; KTag _ -> "tag"; KTagK _ _ -> "tagk"

subscript :: Int -> String
subscript = map (\c -> toEnum (fromEnum c - fromEnum '0' + 0x2080)) . show

label :: Kind -> NodeInfo -> String
label k ni = case k of
  KRoot -> "root"
  KNum n -> show n
  KSucc -> "S"
  KMux -> case niTerm ni of
    "lam" -> "λ"; "app" -> "@"; "pair" -> "⟨,⟩"; "let" -> "let"; "apply" -> "@"; t -> t
  KIterI -> "I"
  KCnt -> "c"
  KCnt' -> "c′"
  KTag j -> "t" ++ subscript j
  KTagK j _ -> "t" ++ subscript j

-- | The ports of a node: their role, and the paper's name where it has one
-- (• for the principal port, l and r for a multiplexer, K, A, S and K, R, B
-- for the counters). The roles follow the conventions in "Net".
ports :: Kind -> String -> [(String, String)]
ports k term = case k of
  KRoot -> [("program", "")]
  KNum _ -> [("parent", "•")]
  KSucc -> [("result", "•"), ("argument", "")]
  KMux -> zip (case term of
      "lam" -> ["parent", "body", "variable"]
      "app" -> ["function", "parent", "argument"]
      "pair" -> ["parent", "first", "second"]
      "let" -> ["pair", "first", "second"]
      "apply" -> ["step", "result", "argument"]
      _ -> ["principal", "left", "right"]) ["•", "l", "r"]
  KIterI -> [("count", "•"), ("parent", ""), ("counter", "")]
  KCnt -> [("to c′", "K"), ("to I", "A"), ("step argument", "S")]
  KCnt' -> [("to c", "K"), ("step result", "R"), ("base", "B")]
  KTag _ -> [("outside", "•"), ("inside", "")]
  KTagK _ _ -> [("outside", "•"), ("inside", "")]

-- Tokens ------------------------------------------------------------------------

dirJSON :: Dir -> Value
dirJSON L = String "L"
dirJSON R = String "R"

ielemJSON :: IElem -> Value
ielemJSON (INum n) = toJSON n
ielemJSON (IPair a b) = toJSON [a, b]

delemJSON :: DElem -> Value
delemJSON Q = String "*"
delemJSON (A n) = toJSON n

sJSON :: IM.IntMap [IElem] -> Value
sJSON s = object [ K.fromString (show j) .= map ielemJSON st | (j, st) <- IM.toList s, not (null st) ]

-- | A token: stacks top first; s leaves out empty stacks.
tokenJSON :: Token -> Value
tokenJSON (Token m i s d) = object
  [ "m" .= map dirJSON m, "i" .= map ielemJSON i, "s" .= sJSON s, "d" .= map delemJSON d ]

recordJSON :: Record -> Value
recordJSON r = object
  [ "resume" .= recResume r, "m" .= map dirJSON (recM r), "i" .= map ielemJSON (recI r)
  , "s" .= sJSON (recS r), "succ" .= recSucc r ]

-- | How a stack changed: the elements popped from the top of the old
-- stack and the elements pushed to make the new one, both top first. The
-- shortest such change is found; the part below is the same list in both.
diffStack :: Eq a => [a] -> [a] -> ([a], [a])
diffStack old new = go (max 0 (la - lb))
  where
    la = length old
    lb = length new
    go p = let q = lb - la + p
           in if p >= la || same (drop p old) (drop q new)
                then (take p old, take q new)
                else go (p + 1)
    -- the machine only changes the tops, so the rest is usually the very
    -- same list in memory; otherwise compare it element by element
    same a b = a `seq` b `seq` (isTrue# (reallyUnsafePtrEquality# a b) || a == b)

deltaJSON :: Token -> Token -> Value
deltaJSON (Token m i s d) (Token m' i' s' d') = object $
  ch "m" dirJSON m m' ++ ch "i" ielemJSON i i'
  ++ [ "s" .= object ss | not (null ss) ]
  ++ ch "d" delemJSON d d'
  where
    ch :: Eq a => K.Key -> (a -> Value) -> [a] -> [a] -> [Pair]
    ch key enc old new = case diffStack old new of
      ([], []) -> []
      (po, pu) -> [ key .= object ["pop" .= map enc po, "push" .= map enc pu] ]
    ss = concat [ ch (K.fromString (show j)) ielemJSON (IM.findWithDefault [] j s) (IM.findWithDefault [] j s')
                | j <- IM.keys (IM.union s s') ]

-- Traces ---------------------------------------------------------------------

data TraceOpts = TraceOpts
  { toMaxSteps      :: Int  -- ^ stop after this many steps ("truncated")
  , toSnapshotEvery :: Int  -- ^ a full token on every step k with k `mod` this == 0
  , toFuel          :: Int  -- ^ the machine's fuel
  , toLinkBudget    :: Int  -- ^ jump traces: reversible steps to look through
                            --   for the 'rev' links
  }

defaultTraceOpts :: TraceOpts
defaultTraceOpts = TraceOpts 200000 1000 200000000 2000000

header :: String -> TraceOpts -> Config -> Net -> [Pair] -> Value
header machine o cfg net extra = object $
  [ "format" .= ("linsyst-trace/1" :: String)
  , "machine" .= machine
  , "share" .= cfgShare cfg
  , "net" .= netDigest net
  , "snapshotEvery" .= toSnapshotEvery o
  , "maxSteps" .= toMaxSteps o
  , "rules" .= object [ K.fromString (ruleName r) .= ruleDescription r | r <- allRules (netTags net) ]
  ] ++ extra

events :: Config -> Kind -> Int -> Token -> [Pair]
events cfg k p tok = case stepEvents cfg k p (tokD tok) of
  [] -> []
  evs -> ["ev" .= map evName evs]
  where evName e = case e of EvAsk -> "ask" :: String; EvAnswer -> "answer"; EvArrive -> "arrive"

footer :: String -> Int -> Token -> Maybe String -> [Pair] -> Value
footer end n tok msg extra = object $
  [ "end" .= end, "steps" .= n, "token" .= tokenJSON tok ]
  ++ [ "result" .= v | end == "root", Token [] [] s [A v] <- [tok], all null (IM.elems s) ]
  ++ [ "message" .= e | Just e <- [msg] ]
  ++ extra

endOf :: String -> String
endOf e = if e == "out of fuel" then "fuel" else "stuck"

-- | The reversible machine's trace, from 'walk'. Line k (k ≥ 1) is step k:
-- the node and port the token arrived at, the rule, the port it left by and
-- the edge it travelled, and the change to the token ('delta', or the whole
-- token on snapshot steps as well). The footer's @steps@ is the number of
-- steps, which is 'stJumps' of the same run.
traceJSON :: TraceOpts -> Config -> Net -> [Value]
traceJSON o cfg net =
  header "reversible" o cfg net []
  : start
  : go 1 initialToken (walk cfg (toFuel o) net initialToken)
  where
    eids = edgeIds net
    edgeOf p = maybe Null toJSON (M.lookup p eids)
    first = target net (0, 0)
    start = object [ "k" .= (0 :: Int), "edge" .= edgeOf (0, 0), "from" .= ((0, 0) :: Port)
                   , "to" .= first, "token" .= tokenJSON initialToken ]
    go :: Int -> Token -> Walk RStep (Either String Token) -> [Value]
    go k prev w = case w of
      s :> rest
        | k > toMaxSteps o -> [footer "truncated" (k - 1) prev Nothing []]
        | otherwise ->
            let tok = rsToken s
            in object ([ "k" .= k, "node" .= rsNode s, "in" .= rsIn s, "out" .= rsOut s
                       , "rule" .= ruleName (rsRule s) ]
                       ++ events cfg (rsKind s) (rsIn s) prev
                       ++ [ "edge" .= edgeOf (rsNode s, rsOut s), "from" .= (rsNode s, rsOut s)
                          , "to" .= rsTo s, "delta" .= deltaJSON prev tok ]
                       ++ [ "token" .= tokenJSON tok | k `mod` toSnapshotEvery o == 0 ])
               : go (k + 1) tok rest
      Halt (Right tok) -> [footer "root" (k - 1) tok Nothing []]
      Halt (Left e) -> [footer (endOf e) (k - 1) prev (Just e) []]

-- | The jump machine's trace, from 'walkJump'. As 'traceJSON', plus each
-- step's effect on the records ('record' pushed, 'count' for S counting
-- itself with the shared question, 'jump' for an answer jump, which
-- carries the whole token and no edge or delta), the record stack on
-- snapshot steps, and 'rev': the step of the reversible machine (same
-- configuration) at which it has the same token at the same port. The
-- links are found by running the reversible machine alongside, for at most
-- 'toLinkBudget' of its steps; after that 'rev' is null.
jumpTraceJSON :: TraceOpts -> Config -> Net -> [Value]
jumpTraceJSON o cfg net =
  header "jump" o cfg net [ "linkBudget" .= toLinkBudget o ]
  : start
  : go 1 initialToken [rootRec] (Just (0, toLinkBudget o, walk cfg (toFuel o) net initialToken))
       (walkJump cfg (toFuel o) net)
  where
    rootRec = Record (0, 0) [] [] IM.empty 0
    eids = edgeIds net
    edgeOf p = maybe Null toJSON (M.lookup p eids)
    first = target net (0, 0)
    start = object [ "k" .= (0 :: Int), "edge" .= edgeOf (0, 0), "from" .= ((0, 0) :: Port)
                   , "to" .= first, "token" .= tokenJSON initialToken
                   , "records" .= [recordJSON rootRec], "rev" .= (0 :: Int) ]
    go :: Int -> Token -> [Record] -> Maybe (Int, Int, Walk RStep (Either String Token))
       -> Walk JStep (Either String Integer) -> [Value]
    go k prev _ links w = case w of
      s :> rest
        | k > toMaxSteps o -> [footer "truncated" (k - 1) prev Nothing []]
        | otherwise ->
            let tok = jtToken s
                (link, links') = advance (jtTo s) tok links
                jumped = jtJumped s
            in object ([ "k" .= k, "node" .= jtNode s, "in" .= jtIn s, "out" .= jtOut s
                       , "rule" .= ruleName (jtRule s) ]
                       ++ events cfg (jtKind s) (jtIn s) prev
                       ++ [ "record" .= object ["push" .= recordJSON r] | Just r <- [jtPushed s] ]
                       ++ [ "count" .= True | jtCounted s ]
                       ++ (case jumped of
                             Nothing -> [ "edge" .= edgeOf (jtNode s, jtOut s), "from" .= (jtNode s, jtOut s)
                                        , "to" .= jtTo s, "delta" .= deltaJSON prev tok ]
                                        ++ snapshot k tok (jtRecords s)
                             Just r -> [ "edge" .= Null, "from" .= (jtNode s, jtOut s), "to" .= jtTo s
                                       , "jump" .= object ["to" .= jtTo s, "record" .= recordJSON r, "add" .= recSucc r]
                                       , "token" .= tokenJSON tok ]
                                       ++ [ "records" .= map recordJSON (jtRecords s) | k `mod` toSnapshotEvery o == 0 ])
                       ++ [ "rev" .= fromMaybe Null (toJSON <$> link) ])
               : go (k + 1) tok (jtRecords s) links' rest
      Halt (Right _) -> [footer "root" (k - 1) prev Nothing []]
      Halt (Left e) -> [footer (endOf e) (k - 1) prev (Just e) []]
    snapshot k tok rs = [ p | k `mod` toSnapshotEvery o == 0
                            , p <- ["token" .= tokenJSON tok, "records" .= map recordJSON rs] ]
    -- find the reversible step with the same port and token
    advance _ _ Nothing = (Nothing, Nothing)
    advance to tok (Just (r, budget, w)) = look r budget w
      where
        look _ 0 _ = (Nothing, Nothing)
        look n b (s :> rest)
          | rsTo s == to && norm (rsToken s) == norm tok = (Just (n + 1), Just (n + 1, b - 1, rest))
          | otherwise = look (n + 1) (b - 1) rest
        look _ _ (Halt _) = (Nothing, Nothing)
    norm (Token m i s d) = Token m i (IM.filter (not . null) s) d

-- | An error, for the visualiser: kind is parse, linearity, type, not-nat
-- or machine; line and column where known.
errorJSON :: String -> String -> Maybe (Int, Int) -> Value
errorJSON kind msg pos = object
  [ "error" .= object ([ "kind" .= kind, "message" .= msg ]
                       ++ concat [ ["line" .= l, "col" .= c] | Just (l, c) <- [pos] ]) ]
