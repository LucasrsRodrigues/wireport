# How the original works (and what this rebuild follows)

## 1. The native program (decompiled)
`/Applications/HTTPie.app/Contents/MacOS/HTTPie` is a 69 KB arm64 Mach-O launcher (sha256 f11a65c4…,
evidence ev_6ea81682…). It has 3 real functions and imports only `ElectronMain`,
`ElectronInitializeICUandStartNode` and `electron::fuses::IsRunAsNodeEnabled` (ev_b85b83a3…). A string search for
request words (Send, Bearer, Basic, redirect, timeout, header, curl, GET, POST) finds nothing (ev_76e392e0…).

| Function | What it does (pseudocode) | Evidence |
|---|---|---|
| `entry` 0x1000005a8 | calls 0x1000006fc and 0x10000060c; if the RunAsNode fuse is on and `ELECTRON_RUN_AS_NODE` is set and non-empty → `ElectronInitializeICUandStartNode`, else → `ElectronMain` | ev_226f449b… |
| `sub_10000060c` 0x10000060c | for stdin, stdout, stderr: `fstat`; if it fails with EBADF (9), reopen it on `/dev/null` | ev_5d038a7c… |
| `sub_1000006fc` 0x1000006fc | empty | ev_509a0e4a… |

Nothing here shapes requests: every feature lives in JavaScript inside `Resources/app.asar`
(`.webpack/renderer/index.js`, extracted in ev_3fa1972e…). Ghidra's decompiler isn't installed for macOS here, so
the built-in decompiler read these three functions; for a launcher this size that is complete.
The rules below are read from the JavaScript, named by webpack module id (the "address" in a bundle).

## 2. Sending a request — renderer sender (`Object.assign({},R2.yr,t)`, uses module 96930)
| Rule | Value | Source |
|---|---|---|
| Options passed to the HTTP client | `{hostname, port, path, method, headers, followRedirects, maxBodyLength: Infinity}` + SSL options | sender at byte 4132390 of index.js; module 96930 `Wo = Number.POSITIVE_INFINITY` |
| Redirect limit | 21 (follow-redirects library default `{maxRedirects:21}`) | follow-redirects module `g(e)` in index.js |
| Request timeout | none is set — the request runs until it answers or is cancelled | sender options above (no `timeout` key) |
| Cancel | abort signal aborts the request | sender `o.addEventListener("abort", …)` |
| SSL on / off | ON `{rejectUnauthorized:true}`, OFF `{rejectUnauthorized:false}` | module 96930 `u.ON/u.OFF`, `lb()` |
| HTTP version | "1.1" | module 41092 |
| Response time | `Date.now()` after the whole body arrived − `Date.now()` just before sending | sender `u=Date.now()`, `y=Date.now()-u` |
| Result fields | statusCode, reasonPhrase, httpVersion, url, headers, body, responseSize, responseTime, sentAt | sender return value |

## 3. Settings — profile model
| Setting | Default | Source |
|---|---|---|
| appTheme | AUTO (choices AUTO, LIGHT, DARK) | profile `DEFAULTS:{appTheme:Po.AUTO, …}` |
| appFollowRedirects — "Automatically follow redirects" | true | same; settings screen text |
| appSslVerify — "SSL certificate verification" | true | same; settings screen text |

## 4. Response — module 49818
| Rule | Formula / value | Source |
|---|---|---|
| Reason phrase | server's status message, else a fixed table (200 "OK", 404 "Not Found", 302 "Moved Temporarily", …) | 49818 `_4` + table `r` |
| Response size | `len("HTTP/1.1 " + code + " " + reason + "\r\n") + Σ(name.len + value.len + 4) + body bytes + 2` | 49818 `qw`; line ending `"\r\n"` from module 36306 |
| Preview limit | over 15,000,000 bytes → `<preview unavailable: response has exceeded 15000000 bytes limit>` | 49818 `aO` (`t=15e6`) |
| Binary detection | a zero byte in the first 1024 bytes → `<binary data>` | 49818 `c` |
| Otherwise | decode as UTF-8 | 49818 `aO` |

## 5. Formatting — module 96031 (+ pretty-ms, module 72875)
| Rule | Formula | Source |
|---|---|---|
| Size | divide by 1024 while ≥ 1024; units B, KB, MB, GB, TB; no decimals for B/KB, one decimal above; no space ("615B", "12KB", "1.5MB") | 96031 `sS` |
| Time | pretty-ms: under 1 s "429ms"; else seconds with 1 decimal, trailing ".0" dropped ("1.2s", "2s"); minutes/hours as "1m 3.4s" | 96031 `LU` → 72875 |
| Sent ago | < 1 min "now", < 1 h "Nm ago", < 1 day "Nh ago", else "Nd ago" | 96031 `BK` |
| Summary line | `[size, time, ago].join(", ")` | response meta component `[a,s,l].filter(Boolean).join(", ")` |
| Status line | "HTTP/<version>" in gray, then "<code> <reason>" coloured | response view `text-code-gray … HTTP/`, `Ou.A_(statusCode)` |

## 6. Colours — module 93602 and stylesheet
| Rule | Value | Source |
|---|---|---|
| Method colours | GET green, HEAD green, POST yellow, PUT orange, PATCH orange, DELETE red, OPTIONS aqua, anything else pink | 93602 map `c` |
| Status colours | by first digit: 1 aqua, 2 green, 3 yellow, 4 orange, 5 red, otherwise yellow | 93602 `A_` / map `l` |
| Code colours, dark | green #73DC8C, yellow #DBDE52, orange #FFA24E, red #FF665B, aqua #8CB4CD, pink #FA9BFA, blue #4B78E6, purple #B464F0, gray #7D7D7D | main.css `*-code-*-dark` |
| Code colours, light | green #429154, yellow #999400, orange #D6701C, red #C7382E, aqua #597082, pink #A854A6, blue #3354A6, purple #70389E | main.css `*-code-*-light` |
| Param/header key colour | orange | `keyClassName:"text-code-orange"` |
| Backgrounds | dark #1C1818 / #191515 / #201C1C, fields #292424, text #F5F5F0; light #F5F5F0 / #EDEDE8 | main.css tokens |

## 7. Request building
| Rule | Value | Source |
|---|---|---|
| Methods | GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS | method enum `["GET","HEAD","POST","PUT","PATCH","DELETE","OPTIONS"]` |
| Send button | "Send", "Sending…" while busy | send button component |
| Params | "Path params" (`:name`, rows can't be added) and "Query params" | params panel |
| Auth | Inherited, None, Basic auth (`Basic base64(user:password)`), Bearer token (`Bearer <token>`), API key (header name or param name) | auth module, types j/E/k/_/P |
| Body | None, Text (Raw, HTML, JSON, XML, YAML), Form (URL-encoded or multipart), GraphQL, File | body model and text format map |
| Variables | `{{NAME}}`; `\{{NAME}}` stays literal | variable help text |
| Import / export | Import cURL; export Raw HTTP, HTTPie CLI, cURL | cURL importer; httpsnippet targets |

## Still estimated
- History keeps the last 200 entries (the original syncs history to its own store; no limit found).
- The exact cURL / HTTPie CLI text layout (the original uses the httpsnippet library); this rebuild writes its own.
- Hostnames ending in `.localhost` get special address lookup in the original; not rebuilt.
- Cloud sync, accounts and the AI assistant are online services of the original and are not rebuilt.
