| # | What I tried | Result |
|---|---|---|
| 01 | Fresh install opens the language page | PASS |
| 02 | Continue is blocked until a language is picked | PASS |
| 03 | Pick languages, double tap Continue: the next page opens once | PASS |
| 04 | No demo code: carry on to sign-up | PASS |
| 05 | 315-letter name at sign-up does not break the page | PASS |
| 06 | Skip voice setup: Home shows all four tools | PASS |
| 07 | Settings opens; point the app at the test server | PASS |
| 08 | The new server address is typed in whole | PASS |
| 09 | Settings: a wrong demo code is refused with a message | FAIL |
| 10 | Settings: the right demo code is accepted | PASS |
| 11 | Home: double tap Start talking, one Back returns Home (opened once) | PASS |
| 12 | Home: double tap Capture, one Back returns Home (opened once) | PASS |
| 13 | Home: double tap Take notes, one Back returns Home (opened once) | PASS |
| 14 | Home: double tap Translate, one Back returns Home (opened once) | PASS |
| 15 | Talk: type a question, get an answer | PASS |
| 16 | Talk: a 500-letter question is answered | FAIL |
| 17 | Translate: hold, speak, the translation appears | PASS |
| 18 | Translate: a quick tap explains that you must hold | PASS |
| 19 | Capture: take a photo, the words are read | PASS |
| 20 | Notes: record, the words appear, Stop makes the summary | FAIL |
| 21 | Notes: Back while recording asks first, nothing is lost by accident | FAIL |
| 22 | No internet, Talk: says so plainly | FAIL |
| 23 | No internet, Translate: says so plainly | PASS |
| 24 | No internet, Capture: no crash, explains or reads on the phone | PASS |
| 25 | No internet, Notes: Stop keeps the recording and offers Try again | FAIL |
| 26 | Internet back: Try again turns the kept recording into notes | FAIL |
| 27 | Close the app fully and reopen: straight to Home, no setup again | PASS |
| 28 | Saved notes and photos are still there after reopening | FAIL |
| 29 | Back on Home leaves the app; reopening works | PASS |
| 30 | No crash or hidden error in the phone's log during all of the above | PASS |
22 passed, 8 failed
