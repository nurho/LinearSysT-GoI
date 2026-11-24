-- | Abstract syntax of Linear System T (Mackie 2017, Section 2).
--
--   t, u ::= x | λx.t | t u | ⟨t, u⟩ | let ⟨x, y⟩ = t in u | n | S t | iter t u v
module Syntax
  ( Name
  , Term (..)
  , freeVars
  , occurrences
  , substClosed
  , pretty
  ) where

import qualified Data.Map.Strict as M
import qualified Data.Set as S

type Name = String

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
