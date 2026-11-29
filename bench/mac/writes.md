| program | implementation | t nodes | written / allocated | what is counted | exact bytes | peak live |
|---|---|---|---|---|---|---|
| ack2-3 | GoI | free | 13.38 KB | token writes | 13,379 | 81 B |
|  | GoI | root | 21.84 KB | token writes | 21,843 | 81 B |
|  | naive closure C | - | 72 B | heap allocated | 72 | 616 B |
|  | hand C | - | 640 B | frames × frame size | 640 | 320 B |
|  | GHC -O2 | - | 60.98 KB | heap allocated | 60,976 | 44.33 KB |
| ack3-2 | GoI | free | 15.69 MB | token writes | 15,691,393 | 177 B |
|  | GoI | root | 25.73 MB | token writes | 25,731,313 | 177 B |
|  | naive closure C | - | 88 B | heap allocated | 88 | 1.27 KB |
|  | hand C | - | 8.26 KB | frames × frame size | 8,256 | 960 B |
|  | GHC -O2 | - | 64.84 KB | heap allocated | 64,840 | 44.33 KB |
| two4 | GoI | free | 491.27 MB | token writes | 491,271,225 | 524.62 KB |
|  | GoI | root | 491.27 MB | token writes | 491,271,225 | 524.62 KB |
|  | naive closure C | - | 408 B | heap allocated | 408 | 1.24 KB |
|  | hand C | - | 0 B | frames × frame size | 0 | 48 B |
|  | GHC -O2 | - | 1.10 MB | heap allocated | 1,102,608 | 44.33 KB |
| church16 | GoI | free | 491.27 MB | token writes | 491,271,225 | 524.62 KB |
|  | GoI | root | 491.27 MB | token writes | 491,271,225 | 524.62 KB |
|  | naive closure C | - | 408 B | heap allocated | 408 | 1.24 KB |
|  | hand C | - | 0 B | frames × frame size | 0 | 48 B |
|  | GHC -O2 | - | 1.10 MB | heap allocated | 1,101,904 | 44.33 KB |
| church18 | GoI | free | 627.36 MB | token writes | 627,356,732 | 2.10 MB |
|  | GoI | root | 627.36 MB | token writes | 627,356,732 | 2.10 MB |
|  | naive closure C | - | 552 B | heap allocated | 552 | 1.45 KB |
|  | hand C | - | 0 B | frames × frame size | 0 | 48 B |
|  | GHC -O2 | - | 4.25 MB | heap allocated | 4,248,800 | 44.33 KB |
| church20 | GoI | free | 2.39 GB | token writes | 2,385,130,556 | 8.39 MB |
|  | GoI | root | 2.39 GB | token writes | 2,385,130,556 | 8.39 MB |
|  | naive closure C | - | 624 B | heap allocated | 624 | 1.58 KB |
|  | hand C | - | 0 B | frames × frame size | 0 | 48 B |
|  | GHC -O2 | - | 16.83 MB | heap allocated | 16,832,696 | 44.33 KB |
| church22 | GoI | free | 4.22 GB | token writes | 4,221,842,492 | 33.55 MB |
|  | GoI | root | 4.22 GB | token writes | 4,221,842,492 | 33.55 MB |
|  | naive closure C | - | 640 B | heap allocated | 640 | 1.66 KB |
|  | hand C | - | 0 B | frames × frame size | 0 | 48 B |
|  | GHC -O2 | - | 67.17 MB | heap allocated | 67,165,384 | 44.33 KB |
| ack3-3 | GoI | free | 1.02 TB | token writes | 1,020,354,540,901 | 305 B |
|  | GoI | root | 1.67 TB | token writes | 1,673,209,643,477 | 305 B |
|  | naive closure C | - | 88 B | heap allocated | 88 | 2.30 KB |
|  | hand C | - | 38.02 KB | frames × frame size | 38,016 | 1.98 KB |
|  | GHC -O2 | - | 112.49 KB | heap allocated | 112,488 | 44.33 KB |
