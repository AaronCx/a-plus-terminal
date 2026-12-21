# Export compliance (encryption)

This inventory covers SSH connections, Monitor sign-in and the separate
Windows invitation flow. It describes the current source tree. Check the
actual candidate and its dependencies before using it for a submission.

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

## Cryptography inventory (2026-12-21)

The shared app template in `project.yml` links the following components
into both the beta and App Store candidate targets.

| Where | What | Used for |
|---|---|---|
| Citadel 0.12.1, SwiftNIO SSH 0.3.6, swift-crypto 3.15.1 | On Apple platforms swift-crypto's `Crypto` module is Apple's CryptoKit. Its `_CryptoExtras` module, which Citadel links, compiles the BoringSSL copy that swift-crypto vendors into the app. Citadel imports that BoringSSL directly in 8 source files (RSA, AES, Diffie-Hellman group 14 with SHA-1 and with SHA-256, its Diffie-Hellman helpers, bcrypt, OpenSSH keys, certificates), has a C target of its own for bcrypt (`CCitadelBcrypt`), and uses the BigInt package (attaswift BigInt 5.7.0) in 6 source files | the SSH connections the user opens: key exchange, encryption of the session, keys and passwords |
| `Packages/PlusRemote`, product `PlusRFB` | First-party client with Apple platform APIs for the cryptographic operations listed below and its own integer arithmetic for Mac sign-in | Monitor connections |
| `Packages/PlusRemote`, product `RemoteCore` | none | the interface the Monitor talks to |

**Beta features.** Meshyy uses Apple's CryptoKit and Security. The separate
Windows invitation UI uses PlusRFB over Apple platform TLS with a certificate
pin and one-time invitation. The Windows host is a standalone .NET app.
It is separate from both Apple bundles.

**Monitor sign-in in both targets**

- The Diffie-Hellman login of security type 30, written by us: a modular
  exponentiation of our own (`BigUInt`, Montgomery multiplication with a
  fixed 4-bit window: `Packages/PlusRemote/Sources/PlusRFB/Handshake/BigUInt.swift`,
  about 400 lines with its comments; the login itself is `AppleDHLogin.swift`
  beside it), MD5 from
  CryptoKit (`Insecure.MD5`), AES-128 in ECB mode and the random bytes from
  CommonCrypto (`CCCrypt`, `CCRandomGenerateBytes`). It is a standard,
  published algorithm, used only to sign in to the VNC host the user names,
  with the account the user enters. This login alone does not encrypt the
  subsequent Monitor session.
- The VNC password response uses DES from CommonCrypto.
- The shared template no longer includes the vendored VNC library or its
  separate CryptoSwift fork. Both targets use the same PlusRFB product.

Before a release, recheck the linked products and the submission answers
above against the exact archive. This change does not submit a new build.

## Note: open-source basis (optional, not required)

a+Terminal's source is published under the MIT License at
<https://github.com/AaronCx/a-plus-terminal>. If a belt-and-suspenders posture
is ever wanted, publicly-available encryption source code can be notified to BIS
under 15 CFR §740.13(e) — a **one-time** email (not an annual report) to
`crypt@bis.doc.gov` and `enc@nsa.gov` with the repository URL. This is
described here as an option only; whether it is needed was not checked.
