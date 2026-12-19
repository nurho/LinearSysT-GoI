-- | The token of the reversible machine and its node rules (Mackie 2017,
-- Definition 2, pp. 4–5, and the node definitions, pp. 5–7; Section 5,
-- p. 11, for the shared question at S and the known base count).
--
-- Where it sits: "Net" builds the network; this module says what one node
-- does to the token. "Machine.Run" repeats 'step' to run a whole program,
-- "Machine.Leap" adds the leap, and "CGen" writes the same rules as C, one
-- block per (node, port).
--
-- A token (m, i, s, d) travels over a fixed network:
--
-- * m: a stack of L and R. A multiplexer pushes which side the token came
--   from, and pops it to send the token back the same way.
-- * i: the iterator stack. Each iterator the token is inside has an entry:
--   the bare count n just after I has read it (and inside the base), or a
--   pair (c₁, c₂) of counters in between (see the counter rules).
-- * s: the saved iterator states, one stack per t node (or per iterator
--   with @--per-iterator@, see "Net"), keyed by the t node's index j.
-- * d: the data stack. ∗ on top means the token is a question ("what is
--   your value?"); n on top means it is an answer.
--
-- Each node looks at the token at the port it arrived at, changes it and
-- sends it out of another port; the token then jumps along that port's edge
-- to the next node. Every rule has an inverse (written with a star), so the
-- machine is reversible: starting from an answer at the root runs the
-- computation backwards (p. 5; see 'Machine.Run.runBackwardWith'). At
-- most one rule fits any token at any port (Lemma 1, p. 10: the machine
-- is deterministic).
--
-- The starred rules are not only for running backwards. In an ordinary
-- run the token uses l* and r* at every multiplexer, the counters' starred
-- rules on its way up, and t_j* on its way back into an iterator. And when
-- an iterator's answer leaves, it goes back through the count term (i₂*),
-- undoing the count's computation (n*, s₂*, s₁* …), until i₁* sends it
-- out to the parent: see the trace of @linsyst trace examples/iter-add.lst@.
--
-- "Question" and "answer" below mean ∗ or n on top of d. The multiplexers,
-- the counters and the t nodes never look at d, so they treat questions and
-- answers alike; for an iterator over numbers, "going down" (towards the
-- base) is a question and "going up" an answer, but over a function type
-- both kinds travel either way.
--
-- Two points the paper leaves implicit, fixed here by replaying the paper's
-- trace of @iter 2 (λx.Sx) 3@:
--
-- * The counters never look at the data stack; they route by the top pair
--   (c₁, c₂) of the i stack alone. Going down, c′ sends the token to the step
--   function while c₂ ≠ 0 and to the base when c₂ = 0 (where (c₁, 0) is
--   replaced by the bare number c₁). Going up, c sends it to the previous
--   step while c₁ ≠ 0 and out to I when c₁ = 0.
-- * t_j moves whatever is on top of i (a pair, or a bare number inside the
--   base) into s[j]; the paper only defines it on pairs.
--
-- 'Config' chooses the S rules: the paper's Section 3 rules (the default),
-- or the shared question of Section 5 ('cfgShare', the C backend's
-- @-DSHARE_SUCC@), where a question passes S unchanged and an answer is
-- incremented on its way back.
module Machine.Rules
  ( DElem (..)
  , IElem (..)
  , Dir (..)
  , Token (..)
  , Config (..)
  , defaultConfig
  , initialToken
    -- * The rules
  , Rule (..)
  , ruleName
  , ruleDescription
  , allRules
  , stepRule
  , step
    -- * Token sizes
  , ielemWords
  , stackWords
  , TokenSize (..)
  , tokenSize
  , sizeBits
  , tokenBits
  ) where

import qualified Data.IntMap.Strict as IM

import Net

-- | Data stack element: a question ∗ or an answer n.
data DElem = Q | A Integer
  deriving (Eq, Show)

-- | Iterator stack element: a count, or a pair of counters.
data IElem = INum Integer | IPair Integer Integer
  deriving (Eq, Show)

-- | An entry of m: the side (left or right) of the multiplexer the token
-- came in by.
data Dir = L | R
  deriving (Eq, Show)

-- | The token (m, i, s, d) of Definition 2 (p. 4). The head of each list
-- is the top of the stack. The field names are printed by @linsyst trace@.
data Token = Token
  { tokM :: [Dir]               -- ^ m: multiplexer sides
  , tokI :: [IElem]             -- ^ i: the iterators the token is inside
  , tokS :: IM.IntMap [IElem]   -- ^ s: saved iterator states, by t node index
  , tokD :: [DElem]             -- ^ d: questions and answers
  } deriving (Eq, Show)
-- | Which rules the S node uses.
newtype Config = Config
  { cfgShare :: Bool  -- ^ Section 5: S reuses its result's question
  } deriving (Eq, Show)

-- | The rules of Section 3.
defaultConfig :: Config
defaultConfig = Config False

-- | The token at the start: a single question at the root.
initialToken :: Token
initialToken = Token [] [] IM.empty [Q]
-- Token sizes ---------------------------------------------------------------

-- | Words of an entry of i or s: a bare count is 1 word, a pair of
-- counters 2.
ielemWords :: IElem -> Int
ielemWords (INum _) = 1
ielemWords (IPair _ _) = 2

-- | Words of a stack of i or s.
stackWords :: [IElem] -> Int
stackWords = sum . map ielemWords

-- | The size of a token: entries of m (one bit each, as in Mackie 2017,
-- Section 5), words of i and of all the s stacks, and entries of d (one
-- word each).
data TokenSize = TokenSize
  { szMBits  :: !Int
  , szIWords :: !Int
  , szSWords :: !Int
  , szDWords :: !Int
  }

tokenSize :: Token -> TokenSize
tokenSize (Token m i s d) =
  TokenSize (length m) (stackWords i) (sum (map stackWords (IM.elems s))) (length d)

-- | The whole size in bits: one per bit of m and 64 per word of i, s and d.
-- The C's @-DMEMSTATS@ counts the same way.
sizeBits :: TokenSize -> Int
sizeBits (TokenSize mb iw sw dw) = mb + 64 * (iw + sw + dw)

-- | The size of a token in bits.
tokenBits :: Token -> Int
tokenBits = sizeBits . tokenSize

-- | The rules of the machine, by the paper's names where it gives them
-- (Mackie 2017, pp. 5-7: n, s₁, s₂, l, r, i₁, i₂, z, s, z′, s′, t_j and
-- their inverses, written with a star). Section 5's shared-question rules
-- of S and its known-base t node have no names in the paper; they are the
-- names of the rules they replace, marked "§5".
data Rule
  = RN | RNInv                          -- ^ n, n*: collect n, drop it off
  | RS1 | RS2 | RS1Inv | RS2Inv         -- ^ s₁, s₂, s₁*, s₂*
  | RSQ | RSA | RSQInv | RSAInv         -- ^ S with the shared question (§5)
  | RL | RR | RLInv | RRInv             -- ^ multiplexer: l, r, l*, r*
  | RI1 | RI2 | RI1Inv | RI2Inv         -- ^ iterator: i₁, i₂, i₁*, i₂*
  | RZ | RSc | RZInv | RScInv           -- ^ counter c: z, s, z*, s*
  | RZ' | RS' | RZ'Inv | RS'Inv         -- ^ counter c′: z′, s′, z′*, s′*
  | RT Int | RTInv Int                  -- ^ t_j, t_j*
  | RTK Int | RTKInv Int                -- ^ t_j with a known base count (§5)
  deriving (Eq, Show)

-- | The rule's name as the paper writes it (t nodes with their index).
ruleName :: Rule -> String
ruleName r = case r of
  RN -> "n"; RNInv -> "n*"
  RS1 -> "s₁"; RS2 -> "s₂"; RS1Inv -> "s₁*"; RS2Inv -> "s₂*"
  RSQ -> "s₁ §5"; RSA -> "s₂ §5"; RSQInv -> "s₁* §5"; RSAInv -> "s₂* §5"
  RL -> "l"; RR -> "r"; RLInv -> "l*"; RRInv -> "r*"
  RI1 -> "i₁"; RI2 -> "i₂"; RI1Inv -> "i₁*"; RI2Inv -> "i₂*"
  RZ -> "z"; RSc -> "s"; RZInv -> "z*"; RScInv -> "s*"
  RZ' -> "z′"; RS' -> "s′"; RZ'Inv -> "z′*"; RS'Inv -> "s′*"
  RT j -> "t" ++ sub j; RTInv j -> "t" ++ sub j ++ "*"
  RTK j -> "t" ++ sub j ++ " §5"; RTKInv j -> "t" ++ sub j ++ "* §5"
  where sub = map (\c -> toEnum (fromEnum c - fromEnum '0' + 0x2080)) . show

-- | A short description of what the rule does to the token.
ruleDescription :: Rule -> String
ruleDescription r = case r of
  RN -> "number n: a question collects the value (∗ on d becomes n)"
  RNInv -> "number n, backwards: the answer drops off its value (n on d becomes ∗)"
  RS1 -> "S: the question goes on to the argument, pushing ∗ on d"
  RS2 -> "S: the argument's answer k comes back as k+1, popping the ∗ below it"
  RS1Inv -> "S, backwards: the question comes back from the argument, popping its ∗"
  RS2Inv -> "S, backwards: the answer k+1 goes back to the argument as k, pushing ∗"
  RSQ -> "S with the shared question (§5): the question goes on unchanged"
  RSA -> "S with the shared question (§5): the answer k comes back as k+1"
  RSQInv -> "S with the shared question (§5), backwards: the question comes back unchanged"
  RSAInv -> "S with the shared question (§5), backwards: the answer k+1 goes back as k"
  RL -> "multiplexer: arriving from the left (l), push L on m and leave by the principal port"
  RR -> "multiplexer: arriving from the right (r), push R on m and leave by the principal port"
  RLInv -> "multiplexer: L on top of m; pop it and leave to the left (l)"
  RRInv -> "multiplexer: R on top of m; pop it and leave to the right (r)"
  RI1 -> "iterator I: its result is asked for; ask the count term, pushing ∗ on d"
  RI2 -> "iterator I: the count n arrives; move it from d to i and go to the counter"
  RI1Inv -> "iterator I, backwards: the count's question comes back, popping ∗"
  RI2Inv -> "iterator I, backwards: the count n goes back from i to d"
  RZ -> "counter c: the count n arrives from I; it becomes the pair (0, n) on i"
  RSc -> "counter c: back from a step's argument; (c₁, c₂) becomes (c₁+1, c₂)"
  RZInv -> "counter c: (0, n) on i; it becomes n and the token goes out to I"
  RScInv -> "counter c: (c₁, c₂) with c₁ > 0; it becomes (c₁−1, c₂), into the previous step"
  RZ' -> "counter c′: back from the base with the bare count n; it becomes (n, 0)"
  RS' -> "counter c′: back from a step's result; (c₁, c₂) becomes (c₁, c₂+1)"
  RZ'Inv -> "counter c′: (n, 0) on i; it becomes the bare count n, into the base"
  RS'Inv -> "counter c′: (c₁, c₂) with c₂ > 0; it becomes (c₁, c₂−1), into the step"
  RT j -> "t node " ++ show j ++ ": leaving the iterator's scope, move the top of i to s[" ++ show j ++ "]"
  RTInv j -> "t node " ++ show j ++ ": coming back, move the top of s[" ++ show j ++ "] back to i"
  RTK j -> "t node " ++ show j ++ ", known base count n (§5): leaving, pop n from i (nothing is saved)"
  RTKInv j -> "t node " ++ show j ++ ", known base count n (§5): coming back, push n on i"

-- | Every rule, with the t rules for stacks 0 .. tags−1.
allRules :: Int -> [Rule]
allRules tags =
  [ RN, RNInv, RS1, RS2, RS1Inv, RS2Inv, RSQ, RSA, RSQInv, RSAInv, RL, RR, RLInv, RRInv
  , RI1, RI2, RI1Inv, RI2Inv, RZ, RSc, RZInv, RScInv, RZ', RS', RZ'Inv, RS'Inv ]
  ++ concat [ [RT j, RTInv j, RTK j, RTKInv j] | j <- [0 .. tags - 1] ]

-- | One step: the token arrives at a port of a node; return the port it
-- leaves from and the new token. This is 'stepRule' without the rule's name.
step :: Config -> Kind -> Int -> Token -> Either String (Int, Token)
step cfg kind port tok = case stepRule cfg kind port tok of
  Right (_, q, t) -> Right (q, t)
  Left e -> Left e
{-# INLINE step #-}

-- | One step, naming the rule that fired. The only definition of the rules.
-- The token arrives at @port@ of a node of kind @kind@; the result is the
-- rule, the port it leaves by, and the new token. A token no rule fits is
-- stuck ('Left'); in a checked program that happens only with
-- @--per-iterator@.
--
-- Each case says: the paper's rule name, whether it handles a question or
-- an answer, and what it does to (m, i, s, d). Anything not mentioned is
-- left as it is.
stepRule :: Config -> Kind -> Int -> Token -> Either String (Rule, Int, Token)
stepRule cfg kind port tok@(Token m i s d) = case (kind, port) of
  -- Number n (p. 5); it has one port, so the token leaves the way it came.
  --   n   question: ∗ on top of d becomes n. The question turns into its
  --       answer here.
  --   n*  answer n (the inverse): n on top of d becomes ∗ again. In a
  --       forward run, it is how a count term gets undone (see the header).
  (KNum n, 0) -> case d of
    Q : d'            -> ok RN 0 tok { tokD = A n : d' }
    A k : d' | k == n -> ok RNInv 0 tok { tokD = Q : d' }
    _ -> bad

  -- Successor S with the shared question (Section 5, p. 11; --share, the
  -- C's -DSHARE_SUCC). The paper's S pushes a second ∗ for its argument's
  -- question and pops it when the answer comes back; here the argument is
  -- simply asked the same question, so d does not grow at S.
  --   s₁ §5   question at the result (port 0): passes to the argument
  --           unchanged.
  --   s₂* §5  answer k > 0 at the result: goes back into the argument
  --           as k−1 (the inverse of s₂ §5).
  --   s₂ §5   answer k from the argument (port 1): leaves as k+1.
  --   s₁* §5  question coming out of the argument: leaves unchanged.
  (KSucc, 0) | cfgShare cfg -> case d of
    Q : _               -> ok RSQ 1 tok
    A k : d' | k > 0    -> ok RSAInv 1 tok { tokD = A (k - 1) : d' }
    _ -> bad
  (KSucc, 1) | cfgShare cfg -> case d of
    A k : d'            -> ok RSA 0 tok { tokD = A (k + 1) : d' }
    Q : _               -> ok RSQInv 0 tok
    _ -> bad

  -- Successor S (p. 6). Port 0 is the result, port 1 the argument.
  --   s₁   question at the result: push a second ∗ (the argument's own
  --        question) and go into the argument.
  --   s₂*  answer k > 0 at the result: the inverse of s₂. Go back into
  --        the argument as k−1 with the ∗ restored below it.
  --   s₂   answer k from the argument, with S's ∗ below it: pop that ∗
  --        and leave by the result as k+1.
  --   s₁*  question coming out of the argument, with S's ∗ below it: the
  --        inverse of s₁. Pop one ∗ and leave by the result.
  (KSucc, 0) -> case d of
    Q : _               -> ok RS1 1 tok { tokD = Q : d }                  -- s₁
    A k : d' | k > 0    -> ok RS2Inv 1 tok { tokD = A (k - 1) : Q : d' }  -- s₂*
    _ -> bad
  (KSucc, 1) -> case d of
    A k : Q : d'        -> ok RS2 0 tok { tokD = A (k + 1) : d' }         -- s₂
    Q : Q : d'          -> ok RS1Inv 0 tok { tokD = Q : d' }              -- s₁*
    _ -> bad

  -- Multiplexer (p. 6): λ, application, pairs and let (ports in "Net").
  -- Questions and answers alike; only m changes.
  --   l    arriving at the left port (1): push L on m, leave by the
  --        principal port (0).
  --   r    arriving at the right port (2): push R, leave by port 0.
  --   l*   arriving at the principal port with L on top of m: pop it,
  --        leave by the left port.
  --   r*   the same with R: pop it, leave by the right port.
  -- An empty m at the principal port is stuck (it does not happen in a
  -- checked program).
  (KMux, 0) -> case m of
    L : m' -> ok RLInv 1 tok { tokM = m' }
    R : m' -> ok RRInv 2 tok { tokM = m' }
    []     -> bad
  (KMux, 1) -> ok RL 0 tok { tokM = L : m }
  (KMux, 2) -> ok RR 0 tok { tokM = R : m }

  -- Iterator I (p. 6): 0 = count term, 1 = parent, 2 = counter c.
  --   i₁   any token entering the iterator from its parent (a question,
  --        when the iterator's value is a number): push ∗ on d and ask
  --        the count term. Every entry asks the count again: the machine
  --        keeps no answers.
  --   i₂   the count's answer n comes back: move n from d to a new entry
  --        of i, and go to the counter c.
  --   i₂*  the token comes up out of the counter with the bare count n
  --        on i (z* has just fired): move n from i
  --        back to d, as an answer going into the count term. The count
  --        term undoes its computation and returns the question …
  --   i₁*  … which arrives here as ∗ on d: pop it and leave by the parent,
  --        with what is below (the iterator's answer) on top of d.
  (KIterI, 1) -> ok RI1 0 tok { tokD = Q : d }                             -- i₁
  (KIterI, 0) -> case d of
    A n : d' -> ok RI2 2 tok { tokI = INum n : i, tokD = d' }              -- i₂
    Q : d'   -> ok RI1Inv 1 tok { tokD = d' }                              -- i₁*
    _ -> bad
  (KIterI, 2) -> case i of
    INum n : i' -> ok RI2Inv 0 tok { tokI = i', tokD = A n : d }           -- i₂*
    _ -> bad

  -- Counter c (p. 7): 0 = to c′, 1 = to I, 2 = the argument of a step.
  -- The top of i is (c₁, c₂): c₂ is how many applications of the step
  -- still lie between the token and the base; c₁ is how many lie between
  -- the token and I. So inside the k-th application of f (counting from
  -- the outside, starting at 0), c₁ = k and c₂ = n−1−k. The counters look
  -- at i only; d may hold a question or an answer.
  --   z    from I, with the bare count n: it becomes (0, n); go to c′.
  --   s    out of a step's argument (going down, into the application
  --        below): (c₁, c₂) becomes (c₁+1, c₂); go to c′.
  --   z*   from c′ with (0, c₂) (going up, out of the outermost
  --        application): it becomes the bare count c₂, out to I.
  --   s*   from c′ with c₁ > 0 (going up): (c₁−1, c₂), into the argument
  --        of the application above.
  (KCnt, 1) -> case i of
    INum n : i' -> ok RZ 0 tok { tokI = IPair 0 n : i' }                   -- z
    _ -> bad
  (KCnt, 2) -> case i of
    IPair a b : i' -> ok RSc 0 tok { tokI = IPair (a + 1) b : i' }         -- s
    _ -> bad
  (KCnt, 0) -> case i of
    IPair 0 b : i' -> ok RZInv 1 tok { tokI = INum b : i' }                -- z*
    IPair a b : i' -> ok RScInv 2 tok { tokI = IPair (a - 1) b : i' }      -- s*
    _ -> bad

  -- Counter c′ (p. 7): 0 = to c, 1 = the result of a step, 2 = the base.
  --   s′*  from c with c₂ > 0 (going down): (c₁, c₂−1), into the result
  --        of the next application of the step.
  --   z′*  from c with (c₁, 0) (going down, no applications left): it
  --        becomes the bare count c₁ (= n), into the base.
  --   s′   out of a step's result (going up): (c₁, c₂) becomes
  --        (c₁, c₂+1); go to c.
  --   z′   out of the base with the bare count n: it becomes (n, 0); go
  --        to c.
  (KCnt', 1) -> case i of
    IPair a b : i' -> ok RS' 0 tok { tokI = IPair a (b + 1) : i' }         -- s′
    _ -> bad
  (KCnt', 2) -> case i of
    INum a : i' -> ok RZ' 0 tok { tokI = IPair a 0 : i' }                  -- z′
    _ -> bad
  (KCnt', 0) -> case i of
    IPair a 0 : i' -> ok RZ'Inv 2 tok { tokI = INum a : i' }               -- z′*
    IPair a b : i' -> ok RS'Inv 1 tok { tokI = IPair a (b - 1) : i' }      -- s′*
    _ -> bad

  -- t node t_j (p. 7): port 1 faces the iterator, port 0 the outside.
  -- Questions and answers alike. The paper defines t on pairs only; here
  -- it moves whatever is on top of i (inside the base, a bare count).
  --   t_j   leaving the iterator's scope (arriving at port 1): pop the top
  --         of i and push it on s[j]. Outside, the token no longer
  --         carries this iterator's state on i.
  --   t_j*  coming back in (port 0): pop s[j] and push it back on i.
  -- An empty s[j] on the way in is the stuck case of --per-iterator.
  (KTag j, 1) -> case i of
    e : i' -> ok (RT j) 0 tok { tokI = i', tokS = IM.insertWith (++) j [e] s }  -- t_j
    [] -> bad
  (KTag j, 0) -> case IM.findWithDefault [] j s of
    e : rest -> ok (RTInv j) 1 tok { tokI = e : i, tokS = IM.insert j rest s }  -- t_j*
    [] -> bad

  -- t node with a known base count n (Section 5, p. 11; see "Net"). On the
  -- base side of an iterator whose count is the literal n, the top of i
  -- is always the bare count n, so it need not be saved:
  --   t_j §5   leaving: pop n from i; s is not touched.
  --   t_j* §5  coming back: push n on i.
  (KTagK j n, 1) -> case i of
    INum k : i' | k == n -> ok (RTK j) 0 tok { tokI = i' }
    _ -> bad
  (KTagK j n, 0) -> ok (RTKInv j) 1 tok { tokI = INum n : i }

  _ -> bad
  where
    ok r p t = Right (r, p, t)
    bad = Left ("stuck at " ++ show kind ++ " port " ++ show port ++ " with " ++ show tok)
