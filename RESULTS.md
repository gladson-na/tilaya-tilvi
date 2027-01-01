| # | What I tried | Result | Note |
|---|---|---|---|
| 1 | The app opens on the language page | PASS |  |
| 2 | Pick a language, double click Continue: the next page opens once | PASS |  |
| 3 | 210-letter name at sign-up does not break the page | PASS |  |
| 4 | Skip voice setup: Home opens | PASS |  |
| 5 | Settings: change the server address | FAIL | never scrolled to: For testing |
| 6 | A wrong demo code is refused with a message | FAIL | never scrolled to: Demo code |
| 7 | Double click Start talking, one Back returns Home | FAIL | {'process': 1960, 'class_name': 'FLUTTER_RUNNER_WIN32_WINDOW', 'top_level_only': True, 'ba |
| 8 | Double click Capture, one Back returns Home | FAIL | {'process': 1960, 'class_name': 'FLUTTER_RUNNER_WIN32_WINDOW', 'top_level_only': True, 'ba |
| 9 | Double click Take notes, one Back returns Home | FAIL | {'process': 1960, 'class_name': 'FLUTTER_RUNNER_WIN32_WINDOW', 'top_level_only': True, 'ba |
| 10 | Double click Translate, one Back returns Home | FAIL | {'process': 1960, 'class_name': 'FLUTTER_RUNNER_WIN32_WINDOW', 'top_level_only': True, 'ba |
| 11 | Talk: type a question, get an answer | FAIL | {'process': 1960, 'class_name': 'FLUTTER_RUNNER_WIN32_WINDOW', 'top_level_only': True, 'ba |
| 12 | Server unreachable (no internet): address changed | FAIL | {'process': 1960, 'class_name': 'FLUTTER_RUNNER_WIN32_WINDOW', 'top_level_only': True, 'ba |
| 13 | No internet, Talk: says so plainly | FAIL | {'process': 1960, 'class_name': 'FLUTTER_RUNNER_WIN32_WINDOW', 'top_level_only': True, 'ba |
| 14 | Close the app and reopen: straight to Home, no setup again | PASS |  |

5 passed, 9 failed
