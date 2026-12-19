{-# LANGUAGE OverloadedStrings #-}
-- | Concrete syntax, parsed with megaparsec (monadic parser combinators).
-- The paper gives only the abstract syntax (Mackie 2017, §2, p. 2); this
-- concrete form is ours. 'parseProgram' is the first stage of the
-- pipeline: it turns a @.lst@ file into a closed 'Term' for "Check".
--
-- A program is a list of closed definitions followed by a main term:
--
-- > add  = \m n. iter m (\x. S x) n;
-- > add 2 3
--
-- Definitions are inlined (copied) into the main term. Copying a /closed/
-- definition is a meta-level convenience and does not break linearity:
-- each copy is used linearly in its own right.
--
-- Syntax:
--
-- > t ::= \x y z. t  |  λx. t
-- >     | let <x, y> = t in t        (⟨ ⟩ also accepted)
-- >     | t t                        (application, left associative)
-- >     | S t  |  iter t t t         (arguments are atoms)
-- >     | x | n | (t) | <t, t>
--
-- Comments start with @--@ (and @{- -}@ blocks are allowed).
module Parser
  ( parseProgram
  ) where

import Control.Monad (void)
import Data.Char (isAlphaNum)
import qualified Data.Set as S
import Data.Void (Void)
import Text.Megaparsec
import Text.Megaparsec.Char
import qualified Text.Megaparsec.Char.Lexer as L

import Syntax

type Parser = Parsec Void String

-- Lexing ---------------------------------------------------------------------

sc :: Parser ()
sc = L.space space1 (L.skipLineComment "--") (L.skipBlockComment "{-" "-}")

lexeme :: Parser a -> Parser a
lexeme = L.lexeme sc

symbol :: String -> Parser String
symbol = L.symbol sc

keywords :: [String]
keywords = ["let", "in", "iter"]

keyword :: String -> Parser ()
keyword w = lexeme (try (string w *> notFollowedBy (satisfy identChar)))

identChar :: Char -> Bool
identChar c = isAlphaNum c || c == '_' || c == '\''

ident :: Parser Name
ident = lexeme . try $ do
  c  <- lowerChar
  cs <- many (satisfy identChar)
  let w = c : cs
  if w `elem` keywords
    then fail ("keyword " ++ show w ++ " cannot be used as a variable")
    else pure w

natural :: Parser Integer
natural = lexeme L.decimal

lambda :: Parser ()
lambda = void (symbol "\\" <|> symbol "λ")

langle, rangle :: Parser ()
langle = void (symbol "<" <|> symbol "⟨")
rangle = void (symbol ">" <|> symbol "⟩")

-- Terms ----------------------------------------------------------------------

term :: Parser Term
term = lam <|> letP <|> app

lam :: Parser Term
lam = do
  lambda
  xs <- some ident
  void (symbol ".")
  body <- term
  pure (foldr Lam body xs)

letP :: Parser Term
letP = do
  keyword "let"
  langle
  x <- ident
  void (symbol ",")
  y <- ident
  rangle
  void (symbol "=")
  t <- term
  keyword "in"
  Let x y t <$> term

-- | Application spine. @S@ and @iter@ take atoms as arguments, so
-- @S x y@ parses as @(S x) y@.
app :: Parser Term
app = do
  h  <- headP
  as <- many argP
  pure (foldl App h as)
  where
    argP = atom <|> lam <|> letP   -- allow a trailing \x. ... argument

headP :: Parser Term
headP = succP <|> iterP <|> atom

succP :: Parser Term
succP = Succ <$> (lexeme (try (char 'S' *> notFollowedBy (satisfy identChar))) *> atom)

iterP :: Parser Term
iterP = do
  keyword "iter"
  Iter <$> atom <*> atom <*> atom

atom :: Parser Term
atom = choice
  [ Num <$> natural
  , Var <$> ident
  , between (symbol "(") (symbol ")") term
  , pairP
  ]

pairP :: Parser Term
pairP = do
  langle
  a <- term
  void (symbol ",")
  b <- term
  rangle
  pure (Pair a b)

-- Programs -------------------------------------------------------------------

definition :: Parser (Name, Term)
definition = do
  name <- try (ident <* symbol "=")
  body <- term
  void (symbol ";")
  pure (name, body)

program :: Parser ([(Name, Term)], Term)
program = (,) <$> (sc *> many definition) <*> (term <* eof)

-- | Parse a program and inline its definitions. Each definition must be
-- closed once earlier definitions have been inlined.
parseProgram :: FilePath -> String -> Either String Term
parseProgram file src = case runParser program file src of
  Left err -> Left (errorBundlePretty err)
  Right (defs, mainT) -> do
    env <- foldl addDef (Right []) defs
    pure (inline env mainT)
  where
    addDef acc (n, body) = do
      env <- acc
      let body' = inline env body
          fv    = freeVars body'
      if S.null fv
        then Right (env ++ [(n, body')])
        else Left ("definition " ++ n ++ " is not closed; free variables: "
                   ++ unwords (S.toList fv))
    -- later definitions shadow earlier ones, so substitute newest first
    -- (foldr applies the last definition first)
    inline env t = foldr (\(n, b) acc -> substClosed n b acc) t env
