-- | Abstract syntax of Linear System T (Mackie 2017, §2, p. 2):
--
--   t, u ::= x | λx.t | t u | ⟨t, u⟩ | let ⟨x, y⟩ = t in u | n | S t | iter t u v
--
-- Where it sits: "Parser" reads text into a 'Term'; "Check" checks it
-- (linearity and types, Fig. 1); "Eval" evaluates it by the reduction rules
-- (Definition 1, p. 3), the oracle for every test; "Net" compiles it into a
-- network (§3); "CNaive" compiles it straight to C, the baseline.
--
-- Main definitions:
--
-- * 'Term', the terms. Linearity (each bound variable used exactly once)
--   is not in the type; "Check" enforces it.
-- * 'freeVars' and 'occurrences': free variables, and how often each
--   occurs (the linearity check counts these).
-- * 'substClosed': substitution of a closed term, all that the closed
--   reduction rules of Definition 1 need, and all that "Parser" needs to
--   copy definitions in.
-- * 'pretty': a printer whose output the parser reads back.
-- * 'Path', 'subtermAt' and 'prettySpans': positions of subterms, used by
--   "Net" to record which subterm each node was made for (and by the
--   visualiser on its branch).
module Syntax
  ( Name
  , Term (..)
  , freeVars
  , occurrences
  , substClosed
  , pretty
  , Path
  , prettySpans
  , subtermAt
  ) where

import qualified Data.Map.Strict as M
import qualified Data.Set as S

-- | A variable's name.
type Name = String

-- | A term. 'Num' is a numeral n, 'Succ' the successor S, and 'Iter' the
-- iterator (Gödel's recursor in its iterative form): @iter n f b@ applies
-- f to b n times (Definition 1: Rec1, Rec2).
data Term
  = Var Name
  | Lam Name Term
  | App Term Term
  | Pair Term Term
  | Let Name Name Term Term     -- ^ let ⟨x, y⟩ = t in u
  | Num Integer
  | Succ Term
  | Iter Term Term Term         -- ^ iter t u v : t is the count, u the step, v the base
  deriving (Eq, Show)

-- | Free variables of a term.
freeVars :: Term -> S.Set Name
freeVars = M.keysSet . occurrences

-- | Number of free occurrences of each variable (used by the linearity check).
occurrences :: Term -> M.Map Name Int
occurrences t = case t of
  Var x        -> M.singleton x 1
  Lam x b      -> M.delete x (occurrences b)
  App a b      -> plus (occurrences a) (occurrences b)
  Pair a b     -> plus (occurrences a) (occurrences b)
  Let x y a b  -> plus (occurrences a) (M.delete x (M.delete y (occurrences b)))
  Num _        -> M.empty
  Succ a       -> occurrences a
  Iter a b c   -> plus (occurrences a) (plus (occurrences b) (occurrences c))
  where plus = M.unionWith (+)

-- | Substitute a /closed/ term for a variable. Because the substituted term
-- has no free variables there is no risk of capture, which is exactly the
-- situation the closed reduction rules (Definition 1) need.
substClosed :: Name -> Term -> Term -> Term
substClosed x v = go
  where
    go t = case t of
      Var y | y == x    -> v
            | otherwise -> t
      Lam y b
        | y == x    -> t
        | otherwise -> Lam y (go b)
      App a b      -> App (go a) (go b)
      Pair a b     -> Pair (go a) (go b)
      Let y z a b
        | y == x || z == x -> Let y z (go a) b
        | otherwise        -> Let y z (go a) (go b)
      Num _        -> t
      Succ a       -> Succ (go a)
      Iter a b c   -> Iter (go a) (go b) (go c)

-- | Pretty printer producing syntax the parser accepts.
pretty :: Term -> String
pretty = go 0
  where
    -- precedence: 0 = top, 1 = application function position, 2 = argument
    go :: Int -> Term -> String
    go p t = case t of
      Var x        -> x
      Num n        -> show n
      Lam x b      -> paren (p > 0) ("\\" ++ x ++ ". " ++ go 0 b)
      Let x y a b  -> paren (p > 0) ("let <" ++ x ++ ", " ++ y ++ "> = " ++ go 0 a ++ " in " ++ go 0 b)
      App a b      -> paren (p > 1) (go 1 a ++ " " ++ go 2 b)
      Succ a       -> paren (p > 1) ("S " ++ go 2 a)
      Iter a b c   -> paren (p > 1) ("iter " ++ go 2 a ++ " " ++ go 2 b ++ " " ++ go 2 c)
      Pair a b     -> "<" ++ go 0 a ++ ", " ++ go 0 b ++ ">"
    paren True s  = "(" ++ s ++ ")"
    paren False s = s

-- | A subterm's position in a term: the child indices from the root.
-- Children are numbered left to right as they are written: λx.t has t as
-- child 0; t u, ⟨t, u⟩ and let ⟨x, y⟩ = t in u have t as 0 and u as 1;
-- S t has t as 0; iter t u v has t, u and v as 0, 1 and 2.
type Path = [Int]

-- | The subterm at a path, if there is one.
subtermAt :: Path -> Term -> Maybe Term
subtermAt [] t = Just t
subtermAt (c : cs) t = case (t, c) of
  (Lam _ b, 0)      -> subtermAt cs b
  (App a _, 0)      -> subtermAt cs a
  (App _ b, 1)      -> subtermAt cs b
  (Pair a _, 0)     -> subtermAt cs a
  (Pair _ b, 1)     -> subtermAt cs b
  (Let _ _ a _, 0)  -> subtermAt cs a
  (Let _ _ _ b, 1)  -> subtermAt cs b
  (Succ a, 0)       -> subtermAt cs a
  (Iter a _ _, 0)   -> subtermAt cs a
  (Iter _ b _, 1)   -> subtermAt cs b
  (Iter _ _ v, 2)   -> subtermAt cs v
  _                 -> Nothing

-- | 'pretty', together with the character range [start, end) of every
-- subterm in the printed text, by path. A range leaves out the subterm's
-- own parentheses, so the text in it is the subterm's 'pretty'.
prettySpans :: Term -> (String, [(Path, (Int, Int))])
prettySpans t0 = let (_, out, sps) = go 0 [] t0 (0, id, []) in (out "", reverse sps)
  where
    -- the state: position, the text so far (a difference list), the spans
    go :: Int -> Path -> Term -> (Int, ShowS, [(Path, (Int, Int))]) -> (Int, ShowS, [(Path, (Int, Int))])
    go p path t st0 =
      let open = case t of
            Lam{} -> p > 0; Let{} -> p > 0; App{} -> p > 1; Succ{} -> p > 1; Iter{} -> p > 1
            _ -> False
          st1 = if open then emit "(" st0 else st0
          (start, _, _) = st1
          (end, o, sps) = body path t st1
          st2 = (end, o, (path, (start, end)) : sps)
      in if open then emit ")" st2 else st2
    body path t st = case t of
      Var x       -> emit x st
      Num n       -> emit (show n) st
      Lam x b     -> go 0 (path ++ [0]) b (emit ("\\" ++ x ++ ". ") st)
      Let x y a b -> go 0 (path ++ [1]) b (emit " in " (go 0 (path ++ [0]) a
                       (emit ("let <" ++ x ++ ", " ++ y ++ "> = ") st)))
      App a b     -> go 2 (path ++ [1]) b (emit " " (go 1 (path ++ [0]) a st))
      Succ a      -> go 2 (path ++ [0]) a (emit "S " st)
      Iter a b c  -> go 2 (path ++ [2]) c (emit " " (go 2 (path ++ [1]) b (emit " "
                       (go 2 (path ++ [0]) a (emit "iter " st)))))
      Pair a b    -> emit ">" (go 0 (path ++ [1]) b (emit ", " (go 0 (path ++ [0]) a (emit "<" st))))
    emit str (n, o, sps) = (n + length str, o . showString str, sps)
