# Export compliance (encryption)

a+Terminal uses only **standard, widely-available encryption**: SSH via SwiftNIO
SSH / Citadel and Apple's OS-provided CryptoKit. It implements no proprietary or
non-standard cryptography of its own. On that basis it qualifies for the
encryption exemption in Category 5, Part 2 — the app calls standard protocols
(SSH/TLS) and the operating system's crypto rather than supplying its own.
No export license, no Encryption Registration Number (ERN), and no annual
self-classification report is required.

## App Store Connect answers

| Question | Answer |
|---|---|
| Does your app use encryption? | **Yes** |
| Does your app qualify for any of the exemptions provided in Category 5, Part 2? | **Yes** — it only uses encryption within standard protocols (SSH/TLS) and Apple's OS crypto |
| Is your app going to be available in France? | Yes (standard exemption covers it) |

`ITSAppUsesNonExemptEncryption` is already set to `NO` in the Info.plist
(see `project.yml`), so App Store Connect won't re-ask per build. Because the
app qualifies for the exemption, there is nothing further to file.

## What cryptography the app contains (fact sheet, 2026-12-16)

This section records facts for the export question. It changes no answer
above and nothing in `project.yml`: `ITSAppUsesNonExemptEncryption` stays
`NO`, and the App Store Connect answers stay as they are. Whether the
exemption still holds is Aaron's decision, and it is under review; until he
has decided, nothing here is a new answer.

Read literally, the first paragraph of this file ("the operating system's
crypto rather than supplying its own") is already not the whole picture:
both app targets compile cryptographic code that is not the operating
system's. All of it is standard, published algorithms, used for
authentication and for SSH; none of it is proprietary.

**In both app targets today** (beta and App Store candidate, the shared
template of `project.yml`):

| Where | What | Used for |
|---|---|---|
| Citadel 0.12.1, SwiftNIO SSH 0.3.6, swift-crypto 3.15.1 | On Apple platforms swift-crypto's `Crypto` module is Apple's CryptoKit. Its `_CryptoExtras` module, which Citadel links, compiles the BoringSSL copy that swift-crypto vendors into the app. Citadel imports that BoringSSL directly in 8 source files (RSA, AES, Diffie-Hellman group 14 with SHA-1 and with SHA-256, its Diffie-Hellman helpers, bcrypt, OpenSSH keys, certificates), has a C target of its own for bcrypt (`CCitadelBcrypt`), and uses the BigInt package (attaswift BigInt 5.7.0) in 6 source files | the SSH connections the user opens: key exchange, encryption of the session, keys and passwords |
| RoyalVNCKit 1.1.0, vendored in `Vendor/royalvnc` | DES in C (its `d3des` target), used by VNC password authentication and by UltraVNC's MS-Logon II login; the CryptoSwift fork it depends on (pinned to revision `a59b4d91ebb22011656c830f874fe7152e183a57`) for MD5, AES-128 in ECB mode and big-integer arithmetic, used only by its Apple Diffie-Hellman login (security type 30); and a 64-bit Diffie-Hellman of the kit's own for MS-Logon II (`UltraVNCBigNum`: a modular multiplication and exponentiation the kit wrote itself, with no library behind it). So the app already contains a modular exponentiation that is not the operating system's | signing in to the computer the Monitor watches. The VNC session itself is not encrypted |
| `Packages/PlusRemote`, product `RemoteCore` | none | the interface the Monitor talks to |

**In the beta target only:** Meshyy (Aaron's own package) imports Apple's
CryptoKit and Security, in `MeshyyConnection.swift` and `TokenStore.swift`.

**What pull request 4d of step 4 adds** (the account login of a Mac in our
own VNC client, PlusRFB):

- The Diffie-Hellman login of security type 30, written by us: a modular
  exponentiation of our own (`BigUInt`, Montgomery multiplication with a
  fixed 4-bit window: `Packages/PlusRemote/Sources/PlusRFB/Handshake/BigUInt.swift`,
  about 400 lines with its comments; the login itself is `AppleDHLogin.swift`
  beside it), MD5 from
  CryptoKit (`Insecure.MD5`), AES-128 in ECB mode and the random bytes from
  CommonCrypto (`CCCrypt`, `CCRandomGenerateBytes`). It is a standard,
  published algorithm, used only to sign in to the VNC host the user names,
  with the account the user enters; it encrypts the name and the password
  for that one message and nothing else. The session after it is not
  encrypted, and no user data is.
- PlusRFB already had, from pull request 4b, the VNC password response,
  with DES from CommonCrypto.
- **Where it ships.** On this branch no app target links PlusRFB:
  `project.yml` lists only `RemoteCore` of the package, so neither app binary
  contains this code yet. Pull request 4c of the plan links PlusRFB into the
  beta target (TestFlight) behind a beta-only switch; the App Store target
  gets it only with step 5, when PlusRFB replaces RoyalVNCKit. At that point
  RoyalVNCKit's own DES and 64-bit exponentiation, and CryptoSwift's MD5,
  AES and big-integer code, leave the app, and the system's DES, MD5 and AES
  plus our own exponentiation take their place.

**Open, for Aaron:** whether these facts change the answers in the table
above, before PlusRFB reaches a TestFlight build and before step 5 reaches
the App Store. The plan's default is that PlusRFB may ship to TestFlight
under the present answer, and that step 5 does not ship without his
decision.

## Note: open-source basis (optional, not required)

a+Terminal's source is published under the MIT License at
<https://github.com/AaronCx/a-plus-terminal>. If a belt-and-suspenders posture
is ever wanted, publicly-available encryption source code can be notified to BIS
under 15 CFR §740.13(e) — a **one-time** email (not an annual report) to
`crypt@bis.doc.gov` and `enc@nsa.gov` with the repository URL. This is
optional; the standard-protocol / OS-crypto exemption above already covers the
shipped app.
