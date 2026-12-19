-- | The token machine of Mackie (2017), and the leaping machine of Mackie
-- (1995). Import this module; it re-exports the three that hold the code:
--
-- * "Machine.Rules": the token (m, i, s, d) and the node rules;
-- * "Machine.Run": the reversible machine's runs, statistics and traces;
-- * "Machine.Leap": the leaping machine and the answer journeys.
module Machine
  ( module Machine.Rules
  , module Machine.Run
  , module Machine.Leap
  ) where

import Machine.Leap
import Machine.Rules
import Machine.Run
