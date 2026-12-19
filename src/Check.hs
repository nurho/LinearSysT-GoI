-- | Static checks for Linear System T: the type system of Mackie 2017,
-- Fig. 1 (p. 3). The second stage of the pipeline: a term that passes
-- 'checkProgram' (closed, linear, of type N) is a program that "Eval" can
-- evaluate and "Net" can compile; the machine's correctness (Theorem 1,
-- p. 10) is stated for such terms.
--
-- Two separate checks:
--
-- * 'checkLinear': the linearity side of the type system. There is no
--   weakening or contraction, so in a closed term every bound variable must
--   occur exactly once in its scope (λ, and both variables of a let).
--   Because every rule with several premises splits the context, this also
--   makes the free variables of the subterms disjoint.
--
--   Note: the (Rec) rule types the step function in its own context Θ, so
--   the step function may have free variables (Ackermann needs this:
--   @λg u. iter (S u) g 1@). Closedness is only a side condition on when the
--   reduction rules may fire, and is handled by the evaluator.
--
-- * 'inferType': simple types N, A ⊸ B and A ⊗ B, inferred by unification
--   (the λ-binders carry no annotations).
--
-- 'checkProgram' runs both and requires type N; 'checkNat' is its last
-- step on its own, for a type already inferred (used by "Main").
module Check
  ( Type (..)
  , checkLinear
  , inferType
  , checkProgram
  , checkNat
  , prettyType
  ) where

import Control.Monad.State.Strict
import qualified Data.Map.Strict as M
import qualified Data.Set as S

import Syntax

-- Linearity --------------------------------------------------------------------

checkLinear :: Term -> Either String ()
checkLinear t0 = do
  let fv = freeVars t0
  unless (S.null fv) $
    Left ("program is not closed; free variables: " ++ unwords (S.toList fv))
  go t0
  where
    go t = case t of
      Var _       -> pure ()
      Num _       -> pure ()
      Succ a      -> go a
      Lam x b     -> once x ("\\" ++ x ++ ". ...") b *> go b
      App a b     -> go a *> go b
      Pair a b    -> go a *> go b
      Let x y a b -> do
        when (x == y) $ Left ("let binds " ++ x ++ " twice")
        once x ("let <" ++ x ++ ", " ++ y ++ "> = ...") b
        once y ("let <" ++ x ++ ", " ++ y ++ "> = ...") b
        go a *> go b
      Iter a b c  -> go a *> go b *> go c

    once x binder body =
      case M.findWithDefault 0 x (occurrences body) of
        1 -> pure ()
        0 -> Left ("linearity: " ++ x ++ " is never used in " ++ binder)
        n -> Left ("linearity: " ++ x ++ " is used " ++ show n ++ " times in " ++ binder)

-- Types ----------------------------------------------------------------------

data Type
  = TNat
  | TArr Type Type      -- ^ A ⊸ B
  | TTen Type Type      -- ^ A ⊗ B
  | TVar Int
  deriving (Eq, Show)

prettyType :: Type -> String
prettyType = go 0
  where
    go :: Int -> Type -> String
    go _ TNat       = "N"
    go _ (TVar n)   = "a" ++ show n
    go p (TArr a b) = paren (p > 0) (go 1 a ++ " ⊸ " ++ go 0 b)
    go p (TTen a b) = paren (p > 1) (go 2 a ++ " ⊗ " ++ go 2 b)
    paren True s  = "(" ++ s ++ ")"
    paren False s = s

type Subst = M.Map Int Type

data TcState = TcState { nextVar :: !Int, subst :: !Subst }

type Tc = StateT TcState (Either String)

fresh :: Tc Type
fresh = do
  s <- get
  put s { nextVar = nextVar s + 1 }
  pure (TVar (nextVar s))

zonk :: Subst -> Type -> Type
zonk s t = case t of
  TVar n     -> maybe t (zonk s) (M.lookup n s)
  TArr a b   -> TArr (zonk s a) (zonk s b)
  TTen a b   -> TTen (zonk s a) (zonk s b)
  TNat       -> TNat

unify :: Type -> Type -> Tc ()
unify a0 b0 = do
  s <- gets subst
  case (zonk s a0, zonk s b0) of
    (TNat, TNat) -> pure ()
    (TVar n, TVar m) | n == m -> pure ()
    (TVar n, t) -> bind n t
    (t, TVar n) -> bind n t
    (TArr a b, TArr c d) -> unify a c *> unify b d
    (TTen a b, TTen c d) -> unify a c *> unify b d
    (a, b) -> lift (Left ("type error: cannot match " ++ prettyType a ++ " with " ++ prettyType b))
  where
    bind n t = do
      when (occurs n t) $
        lift (Left ("type error: infinite type a" ++ show n ++ " = " ++ prettyType t))
      modify (\st -> st { subst = M.insert n t (subst st) })
    occurs n t = case t of
      TVar m   -> n == m
      TArr a b -> occurs n a || occurs n b
      TTen a b -> occurs n a || occurs n b
      TNat     -> False

infer :: M.Map Name Type -> Term -> Tc Type
infer env t = case t of
  Var x -> maybe (lift (Left ("unbound variable " ++ x))) pure (M.lookup x env)
  Num _ -> pure TNat
  Succ a -> do
    ta <- infer env a
    unify ta TNat
    pure TNat
  Lam x b -> do
    a  <- fresh
    tb <- infer (M.insert x a env) b
    pure (TArr a tb)
  App f a -> do
    tf <- infer env f
    ta <- infer env a
    r  <- fresh
    unify tf (TArr ta r)
    pure r
  Pair a b -> TTen <$> infer env a <*> infer env b
  Let x y a b -> do
    ta <- infer env a
    tx <- fresh
    ty <- fresh
    unify ta (TTen tx ty)
    infer (M.insert x tx (M.insert y ty env)) b
  Iter n f b -> do
    tn <- infer env n
    unify tn TNat
    tf <- infer env f
    tb <- infer env b
    unify tf (TArr tb tb)
    pure tb

-- | Infer the (most general) type of a closed term.
inferType :: Term -> Either String Type
inferType t = do
  (ty, st) <- runStateT (infer M.empty t) (TcState 0 M.empty)
  pure (zonk (subst st) ty)

-- | A program is a closed, linear term of type N.
checkProgram :: Term -> Either String ()
checkProgram t = do
  checkLinear t
  inferType t >>= checkNat

-- | Is an inferred type N (or a type variable, which can be N)?
checkNat :: Type -> Either String ()
checkNat ty = do
  _ <- runStateT (unify ty TNat) (TcState 0 M.empty)
  pure ()
