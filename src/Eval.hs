-- | Reference evaluator, written directly from the reduction rules of
-- Definition 1 (Mackie 2017, p. 3: Beta, Let, Succ, Rec1 and Rec2). It is
-- the oracle the token machine is tested against: every @linsyst run@ and
-- every test compares the machine's answer with 'evalNat'. It sits beside
-- the pipeline rather than in it: "Net" and the machines never call it.
--
-- We only evaluate closed terms and never reduce under a λ, so every value
-- we substitute is closed, which is exactly the side condition
-- (fv(v) = ∅) on the Beta, Let and Rec rules. The calculus is strongly
-- normalising and confluent, so this call-by-value strategy reaches the
-- same numeral as any other strategy.
module Eval
  ( eval
  , evalNat
  ) where

import Syntax

-- | Evaluate a closed term to a value: a numeral, a λ or a pair of values.
eval :: Term -> Either String Term
eval t = case t of
  Var x -> Left ("eval: free variable " ++ x)
  Num _ -> pure t
  Lam _ _ -> pure t
  Succ a -> do
    n <- nat =<< eval a
    pure (Num (n + 1))                       -- Succ
  App f a -> do
    vf <- eval f
    va <- eval a
    apply vf va
  Pair a b -> Pair <$> eval a <*> eval b
  Let x y a b -> do
    va <- eval a
    case va of
      Pair v1 v2 -> eval (substClosed y v2 (substClosed x v1 b))   -- Let
      _          -> Left "eval: let of a non-pair"
  Iter n f b -> do
    k  <- nat =<< eval n
    vf <- eval f
    vb <- eval b
    loop k vf vb
  where
    -- Rec2: iter 0 v u → u ; Rec1: iter (n+1) v u → v (iter n v u)
    loop :: Integer -> Term -> Term -> Either String Term
    loop 0 _ acc = pure acc
    loop k f acc = apply f acc >>= loop (k - 1) f

apply :: Term -> Term -> Either String Term
apply (Lam x body) v = eval (substClosed x v body)  -- Beta
apply f _ = Left ("eval: applying a non-function: " ++ pretty f)

nat :: Term -> Either String Integer
nat (Num n) = pure n
nat v       = Left ("eval: expected a number, got " ++ pretty v)

-- | Evaluate a program (closed term of type N) to its number.
evalNat :: Term -> Either String Integer
evalNat t = eval t >>= nat
