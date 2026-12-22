# Export compliance (encryption)

a+Terminal uses only **standard, published encryption algorithms**: for SSH,
for signing in to the computer the Monitor watches and, in the beta target
only, for the Monitor's encrypted Screen Sharing session. It contains no
proprietary algorithm. Part of that cryptography is not the operating
system's: the SSH library brings a copy of BoringSSL, and our own VNC client
does the big-number arithmetic of one login itself. The fact sheet below
lists it.

## What Apple asks for

Apple's table ([Export compliance documentation for encryption](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption/),
read on 2026-12-17):

| Encryption in use | Document to upload |
|---|---|
| Only what the operating system has | none |
| An industry standard algorithm that the operating system does not provide | a French encryption declaration, only if the app is distributed in France |
| A proprietary algorithm that no international standard body accepts | a US classification (CCATS), and the French declaration under the same condition |

The app is in the second row. **It is not distributed in France since
2026-12-17**, by Aaron's decision, so there is no document to upload. People
who got it there before keep it: they go on receiving updates and can
download it again
([Manage availability](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/manage-availability-for-your-app-on-the-app-store/)).

`ITSAppUsesNonExemptEncryption` stays `NO` in the Info.plist (see
`project.yml`). Apple's rule for `NO` is that the app "only uses forms of
encryption that are exempt from export compliance documentation
requirements"
([Complying with Encryption Export Regulations](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations)).
**That holds only while the app is not distributed in France.** Before France
is switched on again, the French declaration has to be filed and accepted.

## App Store Connect answers

| Question | Answer |
|---|---|
| Does your app use encryption? | **Yes** |
| Which kind? | Standard algorithms, in addition to those of Apple's operating system. Nothing proprietary |
| Is your app available in France? | **No**, since 2026-12-17 |

## Not settled

Apple's page says that an app with exempt encryption "might alternatively be
required to submit a year-end self-classification report to the U.S.
government". An earlier version of this file said that none is needed. That
was never checked against the rules, so it is open. Where one is due, it has
to arrive by 1 February for the year before
([BIS, annual self-classification](https://www.bis.gov/learn-support/encryption/annual-self-classification)),
so for 2026 by 1 February 2027.

## What cryptography the app contains (fact sheet, 2026-12-16, last changed 2026-12-21)

All of it is standard, published algorithms; none of it is proprietary. In
the App Store target it is used for authentication and for SSH. The beta
target also encrypts a Mac's Monitor session with it.

**In both app targets today** (beta and App Store candidate, the shared
template of `project.yml`):

| Where | What | Used for |
|---|---|---|
| Citadel 0.12.1, SwiftNIO SSH 0.3.6, swift-crypto 3.15.1 | On Apple platforms swift-crypto's `Crypto` module is Apple's CryptoKit. Its `_CryptoExtras` module, which Citadel links, compiles the BoringSSL copy that swift-crypto vendors into the app. Citadel imports that BoringSSL directly in 8 source files (RSA, AES, Diffie-Hellman group 14 with SHA-1 and with SHA-256, its Diffie-Hellman helpers, bcrypt, OpenSSH keys, certificates), has a C target of its own for bcrypt (`CCitadelBcrypt`), and uses the BigInt package (attaswift BigInt 5.7.0) in 6 source files | the SSH connections the user opens: key exchange, encryption of the session, keys and passwords |
| [a-plus-vnc](https://github.com/AaronCx/a-plus-vnc), product `PlusRFB`, our own VNC client | DES, MD5 and AES-128 in ECB mode, all from the operating system (CommonCrypto and CryptoKit), and a modular exponentiation of our own (`BigUInt`), which the operating system does not offer. Details below | signing in to the computer the Monitor watches: the VNC password response (DES), and a Mac's account login of security type 30 (the rest). The VNC session itself is not encrypted |
| a-plus-vnc, product `RemoteCore` | none | the interface the Monitor talks to |

**In the beta target only:** Meshyy (Aaron's own package) imports Apple's
CryptoKit and Security, in `MeshyyConnection.swift` and `TokenStore.swift`.
And `PlusARD`, a third product of a-plus-vnc: Apple's own login of type 33
and an encrypted Screen Sharing session. Its table is below, under "What
pull request 6c of step 6 adds".

**PlusRFB's logins in detail** (the account login of a Mac came with pull
request 4d of step 4):

- The Diffie-Hellman login of security type 30, written by us: a modular
  exponentiation of our own (`BigUInt`, Montgomery multiplication with a
  fixed 4-bit window: `Sources/PlusRFB/Handshake/BigUInt.swift` in a-plus-vnc,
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
- **Where it ships.** In both app targets since 2026-12-21 (step 5), when
  PlusRFB replaced the third-party client RoyalVNCKit 1.1.0. That client's
  own DES in C and its 64-bit Diffie-Hellman for UltraVNC's MS-Logon II, and
  the MD5, AES and big-integer code of the CryptoSwift fork it brought, left
  the app with it. The system's DES, MD5 and AES plus our own exponentiation
  took their place. Every App Store release up to 1.0.4 has the old code.

**What this changes:** nothing in the answers above. Our own exponentiation
is a standard, published algorithm that the operating system does not offer,
so it belongs to the same row of Apple's table as what is there already.

**What pull request 6c of step 6 adds** (stage A1 of our own Apple Screen
Sharing client, PlusARD, `Sources/PlusARD` in a-plus-vnc): Apple's
login of type 33 and Apple's encrypted session. Every cipher and digest is
the operating system's; our own code is the big-number arithmetic.

| Function | Algorithm | Whose code | Used for |
|---|---|---|---|
| sign-in without sending the password, and proof of both sides | SRP (RFC 5054's 4,096-bit group, generator 5) with SHA-512 | the modular arithmetic is ours (`BigUInt` and `MontgomeryModulus` in `Sources/PlusRFB/Handshake/`); the digests CommonCrypto | logging in to the user's own Mac with the account the user enters |
| stretching the password | PBKDF2 with HMAC-SHA-512 | CommonCrypto (`CCKeyDerivationPBKDF`) | the same |
| hiding the account name | RSA encryption with PKCS #1 version 1.5 padding | Security (`SecKeyCreateEncryptedData`) | the same |
| unwrapping the session key | AES-128 in ECB mode | CommonCrypto (`CCCrypt`) | starting the encrypted session |
| confidentiality of the session | AES-128 in CBC mode | CommonCrypto (`CCCryptorCreate`, `CCCryptorUpdate`) | the screen, keys and pointer between the phone and the user's Mac |
| integrity of the session | SHA-1 over a counter and each record | CommonCrypto | the same |
| random numbers | the system's generator | CommonCrypto (`CCRandomGenerateBytes`) | the secret of the key agreement, the filler of the records |

- **What is new with it:** the app encrypts user data itself. Until now
  every VNC session of the Monitor was in the clear and only SSH was
  encrypted. The algorithms are standard and published; the protocol that
  puts them together is Apple's own Screen Sharing protocol, which Apple
  does not publish.
- **Where it ships:** the beta target (TestFlight) links PlusARD since pull
  request 6e, behind Settings, Diagnostics, Mac monitor backend, which is off
  by default. The App Store target does not: `scripts/check-no-meshyy.sh`
  refuses its name in that binary. Both targets share the Info.plist that
  declares `ITSAppUsesNonExemptEncryption` `NO`. Build 80 does not have it.

**What this changes:** nothing in the answers above. **Aaron decided on
2026-12-21, before the first build with PlusARD (81, TestFlight), that they
stay as they are:** the session is encrypted with standard, published
algorithms, which is what the answers say, and the app is not distributed in
France. The decision rests on the table above. When PlusARD gets another
algorithm, or France is to be switched on again, it has to be looked at anew.

## Note: open-source basis (optional, not required)

a+Terminal's source is published under the MIT License at
<https://github.com/AaronCx/a-plus-terminal>. If a belt-and-suspenders posture
is ever wanted, publicly-available encryption source code can be notified to BIS
under 15 CFR §740.13(e) — a **one-time** email (not an annual report) to
`crypt@bis.doc.gov` and `enc@nsa.gov` with the repository URL. This is
described here as an option only; whether it is needed was not checked.
