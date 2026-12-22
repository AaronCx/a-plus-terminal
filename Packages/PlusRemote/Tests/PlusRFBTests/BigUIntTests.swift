import Foundation
import XCTest
@testable import PlusRFB

/// `BigUInt`: reading and writing bytes, comparing, and the Montgomery
/// power.
///
/// The vectors are our own. Each was computed with Python's own integers and
/// its three-argument `pow`, which share no code with ours, from fixed seeds,
/// by a program that is not part of this package: it draws odd moduli of a
/// given number of bits and writes each number in as many bytes as it is
/// meant to be read with, leading zero bytes kept. The same program made
/// 5,284 more cases, from 2 to 4,096 bits, which were checked once outside
/// this package, optimised and not; the table here is the few that an
/// unoptimised run in the simulator can afford.
final class BigUIntTests: XCTestCase {
    private struct Vector {
        let name: String
        let m: [UInt8]
        let e: [UInt8]
        let b: [UInt8]
        let r: [UInt8]

        init(_ name: String, m: String, e: String, b: String, r: String) {
            self.name = name
            self.m = hex(m)
            self.e = hex(e)
            self.b = hex(b)
            self.r = hex(r)
        }
    }

    /// Modulus, exponent, base, and the base to the exponent modulo the
    /// modulus in as many bytes as the modulus.
    private static let vectors: [Vector] = [
        Vector("size 64",
               m: "b0 d8 a6 fa 79 c3 6c 21",
               e: "ff f6 33 ef 5a de 65 ce",
               b: "0d b4 cd 36 c8 95 3f e6",
               r: "a7 12 1b 26 cb 5a 44 ff"),
        Vector("size 128",
               m: "f4 06 03 75 72 b5 07 2c 07 2e ae 79 66 55 55 f1",
               e: "99 e6 8b ac a9 ab 78 66 60 e2 34 f1 00 62 c0 4d",
               b: "67 d0 fb e0 3f bd 40 e4 37 c6 cc 47 bf 44 68 83",
               r: "00 d4 3e 01 5f 8a 5d 9f 57 af 16 ac c6 81 31 14"),
        Vector("size 256",
               m: "c2 e9 2a 36 04 a5 41 6b 3b 34 82 da d8 3c af fb 55 f9 78 97 9c ea db ea 36 4c 46 65 b2 2b 07 3f",
               e: "91 31 f6 8f 33 89 07 40 e6 f5 5f fa 8c c7 c3 4f b0 e0 70 8a a5 f7 15 a1 c4 2c 0f cf 13 5f e2 ff",
               b: "7d 87 a7 5c 49 7e 84 77 39 62 59 76 91 e3 af a1 86 d5 ba e3 d8 4e c9 4f 30 1a 26 40 1e 8b 06 d1",
               r: "bd 9f 55 f0 3c f9 0e e2 a5 cf 77 07 bf 1e a3 b4 6f 0b 6b e3 d5 8b df 16 6d f8 93 68 a3 ba f8 1e"),
        Vector("size 1024",
               m: """
                   8b 37 76 1f 2b 8e 27 d7 33 7f f0 2e 8f 87 e1 af 77 7d 89 73 23 cf 17 5d 5c fe ee c0 ed 1f f0 52
                   eb 88 b8 35 b0 43 4d 4b ed b0 af 1f 00 21 75 a2 06 d0 ab 61 9e da 28 d5 b8 8f 53 74 44 be 6e 56
                   8a 44 d7 1f 60 2b ab 23 28 dc 0b b3 b6 b3 33 3f a4 9c af 04 77 6a 0e 66 37 42 41 6f 0d 43 2a 7a
                   9d 80 ec 03 20 d4 55 a5 32 73 37 5a fc 3b 81 3e 13 95 fd ff 27 37 9e e4 47 48 61 10 91 87 a9 7d
                   """,
               e: """
                   8f 86 e2 13 93 be 95 a4 36 ab 6f 8b 98 7c 7f 5a dc c4 75 89 fc 3d 7c 9d ec 09 9e 92 bc 3c 2b a9
                   a1 95 e4 a0 b6 87 f8 f8 f0 ec b5 8d d5 09 4f 57 d3 23 d6 19 ab 78 48 46 09 5c 61 11 f6 f4 f8 a5
                   f6 bc 08 40 b3 74 8e 4c 7c eb 8c d3 5d 85 34 9a 8f 6e c1 e4 ac f9 a1 1c 76 f4 c1 7e d2 e0 e0 a1
                   5a 05 b7 69 2e ee be 4d f7 ab 7e 20 3d e0 39 97 df 5b c8 ba ef 86 dc 25 57 a7 9b 93 3f 2d 1c 23
                   """,
               b: """
                   63 66 f6 e4 a2 bb ed df 7f 0d 10 26 8a 16 1a 41 da d8 36 80 42 e1 74 a1 e2 e2 db b5 d2 e2 9c c6
                   8f 12 9e e4 58 c2 22 6d 3d 18 86 0f fb 1c 97 d5 d0 9e 26 b1 26 41 f0 ce 6a ee 15 49 32 8a 4e 3e
                   5d 21 ca ea de 6d 70 ef f4 8f e8 ee 06 7a 64 fa 19 d0 3f 68 20 3c 7a f6 1c 20 5e 69 7b 70 e0 10
                   7f 8c 6b 22 0b ce 0f 02 ba dd cf 7d 27 94 c9 ea 38 98 42 a2 db 60 61 32 3d 1d b5 35 d0 c2 af 8b
                   """,
               r: """
                   3b ef b2 cd b5 19 55 c1 c0 1c 28 30 77 21 02 51 84 1c f5 5d 3a ea 92 fc 06 51 56 3f f3 5f d7 58
                   32 8f e4 c1 66 d6 c2 d8 4a bb b6 4c ac f4 56 28 a9 c7 35 3e 1c 8f 6c 50 2d ca 1b 90 d6 ea 07 dc
                   1b d9 11 7a 56 01 3e 29 62 47 b2 06 ff af b3 71 58 ee 0f 57 82 b2 00 b7 21 3f 70 f7 55 3e 47 3d
                   76 a5 84 8a a8 eb 0d d6 f1 f5 9f 55 cf 10 2e 21 8c 50 db 68 de 39 4d 88 a7 6a 66 64 08 f8 c8 3d
                   """),
        Vector("size 2048",
               m: """
                   8c 4b da 59 e4 f2 d8 2f 3d b2 59 7d 29 88 dc c6 4e 33 10 66 ac 2a 6a 3b 35 9b 39 9c 25 0f f6 0e
                   a0 a0 a6 0d fc 6a 2e 56 69 1c 4a b9 8a 24 5b 9f a8 22 a8 e9 7a 8b ae 7b e4 60 73 56 b2 7c 09 5c
                   7c 52 3a 7a 29 aa 56 af 53 24 84 f3 bc a9 4d 9c af ab bb 32 c7 38 86 13 f5 1c 5b c3 ae 29 6a d3
                   86 2d e0 f4 ff 11 be 5a 28 69 93 49 12 d3 da e9 aa a9 ea 2f 80 01 7f d7 be c6 70 8d b0 c0 1f fc
                   26 b6 ec a1 2a ee 4b 3c 29 23 76 c6 2e f5 b1 2a 15 f9 56 48 f1 e7 02 c9 c4 f5 3d 17 c2 2f d3 02
                   eb 2e 58 52 32 5c 9b 79 02 7c f6 c0 82 79 ad 7a 22 2a a9 0d 06 18 8d af 1b b9 d4 b0 b2 19 4b 5f
                   85 69 e5 73 d2 8b 74 c7 4a 6d 69 8f 4c 6d d2 43 57 ab e5 64 02 f3 cb bc 8c f4 c3 3c 17 24 a5 89
                   f3 c1 2b 98 e3 d1 9a 2d 93 48 92 05 4e 63 16 dc 5e 97 6f 42 0b ce ae e0 68 51 a0 85 cd 32 b9 5f
                   """,
               e: "c8 3f 0d 46 3f 20 06 b3 12 0b db ae a0 00 48 2c 3d 70 c3 9f",
               b: """
                   50 40 ce 22 72 d1 a6 0e 36 38 54 af 5e 7c c5 70 94 71 f9 fb 26 1a c9 e6 45 9c e7 6e cc 61 2e 07
                   a1 a0 06 4a b5 96 4b b1 29 9f 72 f8 9c 9e fc d1 de 8c 25 56 e7 4d 41 39 27 e0 af 4a 12 0a f0 44
                   2e 26 22 ca b7 2c a1 4a f3 4f e8 34 5e 21 26 70 3b d7 43 7e 7c a7 16 df 29 df 2e 54 f2 16 fc 17
                   d9 f9 cb a2 cc d7 ce f2 fe 3c ac 2d 24 0b 31 d4 1e d1 72 25 4c bd c3 fc aa e8 13 02 a8 7d 1a e0
                   0b 74 27 71 27 40 3d 82 0e 1c 48 ad 58 4c 19 25 f8 17 d5 08 04 c7 2e cb fd 4f e2 6e d1 5d 9b 36
                   52 a1 3b 17 7f 76 c7 fd 30 d1 9d 42 dc c1 0b 93 50 d4 4c 2a 8b e3 be e1 52 ec 61 6e d9 b9 c3 47
                   7b 64 19 01 7f 38 e9 c7 10 96 a2 67 aa 05 e4 6b 60 eb 78 60 8e 8f 40 70 5b 09 24 a0 30 61 f3 16
                   65 8a 83 ea 7f fc 17 a5 33 ab 97 26 5c 81 fc f2 d2 4c a2 36 2c 94 d6 1a ee 5e b9 1b f8 ce 5a 3d
                   """,
               r: """
                   2c bd 7b cc 14 77 c4 82 62 4c 1f a4 8b ab 4f 86 87 d4 70 ce c7 4c 62 75 38 59 6e 9f 91 4f 18 24
                   7a 1f 2d 99 13 18 05 32 75 e5 e7 09 fa 1a 7d 40 79 74 41 af 35 28 04 68 b2 7e 9f 93 e2 e4 bf b6
                   93 ac 72 de 4c 3f fe 5c 55 64 4a f1 62 5f b6 9d 08 c2 99 41 58 4b 66 ea 7c cf 93 45 6c bd f4 62
                   64 df 45 c8 67 cf 06 11 56 46 e6 22 7a d5 ac b4 ed ba ee 94 b2 5e c0 35 91 9c 12 cb 5c 3d 80 0c
                   58 1d 0d 2f 6f b9 73 93 0e 47 cf f6 29 14 c5 0b 95 ff 8e 46 71 e6 65 4f a8 e8 23 ae 86 be f6 27
                   40 3d 58 c5 09 01 7b bc 42 64 1f 80 e8 00 c9 96 db 37 fc 61 f2 11 cd f4 ce 55 ba 89 77 17 c3 47
                   0e e2 f6 09 b6 fc 1d cb da ca 47 b1 52 67 ac 88 4e 4b 16 bf 65 ee 79 a1 2e 2d da f4 2c 1d f7 52
                   9c 52 32 33 bf 1f 0f 94 5c 16 fc 84 be fe 52 91 0a 07 c5 6c 8e c3 34 d5 97 55 32 85 9c 51 3a cb
                   """),
        Vector("size 4096",
               m: """
                   9e 88 1d 18 17 f5 cb f5 e0 fc 16 52 f6 7b c6 c1 60 cf 53 57 f9 6d 98 d3 e9 3f e7 af d2 b3 48 7a
                   1a 54 7a 7d 25 78 2e c8 e7 8f 82 63 e5 0a 40 c3 d0 09 3e be 5e c6 11 2e a0 c6 3c 6e c8 a7 a3 84
                   32 c7 3a 31 55 cd ba e1 be 32 30 f9 cf 28 1c 7e f3 54 5f 1d 48 a4 3c 52 78 1b a3 96 65 c3 51 74
                   89 ea 1d 40 cf 77 ef 77 b7 48 f2 6d 7a a5 3c da 79 37 1a 6d f2 9c b3 e3 d0 80 db b7 f6 4b 00 ab
                   5c 40 ea 74 b6 5b 8b 24 ad 78 2d 52 d8 09 72 97 74 92 9c eb a9 ba e5 72 ec 26 b6 24 d4 69 bf 25
                   3a 59 31 ab 18 8a e0 fb 1c 3e f9 56 60 e0 5f df e8 a2 43 87 94 c8 e3 be 05 bf 32 9a 21 01 be 64
                   b6 c0 5c 39 cf 1f a4 d7 94 87 a6 d4 16 1d de 42 4b 0f 11 64 7c 91 15 99 a2 02 6c 70 e1 81 1f 98
                   73 20 87 fd 36 4e c8 35 a4 36 07 8a 64 d9 46 78 f2 51 c4 c2 cd a0 cd 6f 01 e4 05 03 75 03 ee 89
                   2b 1b ac 2e f4 a6 d6 6f 57 b2 55 bc 5e 56 4b 19 45 fd 7b 36 cc f2 78 60 bb 03 ca 60 cc 2c 08 2f
                   f9 f2 48 79 78 f9 73 58 b5 3f ba 7e 4c 07 8d 01 ec 10 8e 60 dc e7 17 11 12 95 a7 d1 06 3c 90 08
                   80 98 4a d9 e4 ad 9a ee 9f 68 94 40 88 ac c3 2b 5d 8e 57 e1 17 60 bc 8e 56 bd 4a 60 a2 7d b6 9b
                   3d 2e 4b 8c 6b df 38 4e fe 65 ee 18 fa a3 90 f4 c3 fb 89 49 ce 6a f3 a4 9c ef 90 c2 79 f6 13 b2
                   18 67 1c f9 4b ca cf 20 50 52 a3 a1 d0 13 93 2d 73 01 06 8b e4 9a dc 1e 76 3a d5 dc 21 69 e5 91
                   8b 86 17 90 e3 20 15 da 36 4a a8 53 1b 50 3b 28 b8 32 e7 c8 43 ca 5d 66 75 69 92 ff f9 4d 9a 47
                   e0 a8 50 08 66 ae 00 da 71 b2 ec 75 c2 e5 ec f1 71 72 80 95 6b ba fa 7d a8 7d 55 10 84 aa 83 51
                   0e b0 07 d5 30 3e 4b 72 31 0c fb f8 5b 75 dd cf d3 06 99 99 a5 c6 53 07 e1 75 70 41 20 75 a0 ed
                   """,
               e: "80 6c c3 f1 a3 01 79 07 92 33 85 f4",
               b: """
                   17 4d f3 a0 c6 45 ab a7 04 ab ce 2c 71 2e 8d 05 f0 77 19 ba be 18 55 0f ed fe 5b 7d 1c c0 f3 b4
                   7a 2c 44 1e 05 fd f0 60 c3 5f ca 07 9b b7 8d da 60 51 7b ad 38 c0 86 2a 30 55 67 57 9b 73 8d f0
                   0c ee c4 20 f6 34 16 38 9d ce 3e 4d c2 32 33 b6 8d ca c1 a0 3e d0 9d 0c 65 41 24 ac 56 a3 d4 e9
                   cc d3 b1 84 bb 37 00 4d 8f f3 c3 50 03 17 fa ba da a6 d4 5c 6f 86 34 77 6e 56 2c 51 ad 01 02 ee
                   b2 74 a5 98 f8 ca a3 9c 06 8f c0 63 4c e4 3a 5f e3 07 c1 c3 4d 72 43 f3 db 7f 77 7b db 62 2e 26
                   89 d4 aa 6b 9b 8f 36 a9 a5 dc a4 d7 70 7b 92 c1 40 cc 21 ce 7d 01 cd 26 8f f9 50 e0 0c 49 4d 44
                   f5 75 8e ed 39 2e 8a ba 26 d5 22 ab f6 a3 a5 73 07 8c b5 15 1f 25 05 a2 67 93 99 ac 14 8d 89 ac
                   36 96 ee 52 09 db 9d de 74 52 00 aa 2f c8 5c 46 ee ac 47 9c c5 f1 57 9d 75 65 7a c5 7e 8d 0d 6c
                   dd a1 de e3 40 70 38 03 a4 2a 76 56 61 1a da 82 ce 4a 4e ec ee 24 a0 9a 85 15 ed 1a 09 f3 be d1
                   2a eb 11 d9 f0 df f3 8a d4 b2 56 fe 56 82 48 c7 6d 0e c4 71 5f 5a b5 e0 bb cb f2 d2 9f e7 20 82
                   24 b1 81 a3 30 10 32 49 39 73 93 6b c3 c3 85 fa eb 69 a0 6c 23 51 02 a6 b9 c7 21 c8 a6 be 62 cc
                   5d c5 7e 7f 64 7b 17 5e c7 54 e2 de 01 23 c5 da 83 38 56 4c fb d0 1f 0c 5b 72 96 3d 9e 5e ba c6
                   41 1a 06 bd 0e 24 61 7f 41 00 7b 7d 53 c2 7e 54 d8 e9 b9 cf a2 9b a0 2d 27 37 66 00 a8 c3 6b ae
                   32 a3 fe 15 fc 9a 49 ae 82 37 38 35 39 5a 1a 46 8d 14 e9 1e 4d 5c ce 7b 8a e0 d0 db b1 1c 84 ae
                   2f 94 62 6d aa 93 74 18 32 59 69 dc b0 37 f6 71 a6 90 62 94 7b 29 81 b3 39 ea 44 df 75 69 d1 0b
                   e2 26 5b 47 9d 97 cb dd cd 7c ec f0 0b b4 39 10 45 0d ac bd c1 2c 10 14 27 45 51 e1 c6 60 29 9c
                   """,
               r: """
                   83 1e 8f 0a a7 ff 1c 60 1c 95 e0 b4 e8 08 59 a7 c7 75 a5 a8 40 20 40 79 24 38 06 41 8a d3 f5 73
                   ea d7 97 3d 16 88 01 29 14 e0 63 8e d1 72 d2 08 0f 0b 41 50 a5 63 30 6b 7c 5b 2f 0d 87 fa c8 95
                   e1 d1 96 48 72 a3 ef 36 6c 33 86 58 fc 1a 7a c1 fa ed 79 40 29 3d b2 f8 ef 9b eb b9 5f c2 0e 1f
                   8e 29 81 97 44 f2 44 3a 31 c6 bd ec b4 4b 93 69 c7 cc a7 51 a5 55 77 96 f1 a6 39 c9 35 3a bb 44
                   49 3f df 14 39 7b 8e b4 8d 15 34 37 50 9a e8 5e 9b 54 75 e8 20 13 67 fe 1e 48 de 62 cb 75 d1 86
                   22 12 38 7e b0 49 3e 04 45 38 a8 c8 f0 15 08 dc 6f 57 ac 7f 1a 59 4e 28 ef 5a 2c 20 48 1b a4 40
                   93 53 73 b2 95 5e d0 1b e9 d5 f9 71 88 0c 9c c3 c2 10 2a 1f 32 ba ca 3e 42 2c 8e 20 d9 42 9b 51
                   86 44 80 13 f7 eb c7 e1 85 27 69 b7 0a 6b 2f 55 1e 83 1f b9 a7 e5 65 13 f6 3b 83 07 5c a0 2d 16
                   01 ba dc f8 7d ad da bd c0 c1 08 79 0c 6c d9 9f 3d 7e 12 07 72 c3 77 ba ad 96 98 5e 72 b8 b2 8b
                   e5 b9 86 fe ee 66 b9 9e 01 c8 51 08 41 b5 29 3e 5b be dd 11 8b cb 86 86 a1 a0 4d ba 7a 44 90 c4
                   4f 35 05 44 27 d0 f6 37 97 30 5e 18 dd c1 f9 3b 32 57 9d b8 90 d1 bc b9 03 09 8f e4 8e 64 23 b4
                   aa bd 36 3e de 3c c9 05 78 0e 34 84 59 37 89 27 2e dd fd cc 1e b1 28 5c 41 ac 39 dc 01 69 e6 44
                   2b 26 ff 0b 53 ed 2d 21 27 75 81 ba a1 ff 83 31 be 0f 2b 08 3e ec 5d 7f 98 0a 00 6d f7 95 96 ae
                   27 7f 6e 68 91 ae 75 0d 6d ea f8 8e 6b 36 e4 04 12 86 ea 29 8e 4a 85 bd 5f 1d 56 3e fc ae 76 37
                   40 e5 31 78 b1 d4 d9 cb bb 7b 4e 3f 2c 67 0a cb 10 88 8c a6 dd f7 d6 19 7a 37 93 e1 ef d1 32 fc
                   1d 5d 89 6b 21 4a d0 7f fb d3 67 d7 fb 98 b8 30 38 89 67 34 ee b3 a4 48 7c 45 b0 e6 b5 17 da 1b
                   """),
        Vector("limb boundary 63",
               m: "5d 97 f0 f5 bb 29 e5 e7",
               e: "21 42 f4 14 1e 3f 59 47",
               b: "4b e9 56 85 b9 83 fc f1",
               r: "1e 5c 18 20 7c a6 ee d6"),
        Vector("limb boundary 64",
               m: "81 e3 55 35 94 22 d4 ff",
               e: "21 79 1e f7 be fa 28 43",
               b: "45 51 e7 d7 19 e4 a7 85",
               r: "24 62 20 45 fe fc 49 17"),
        Vector("limb boundary 65",
               m: "01 d5 ee 12 c8 0c 40 2a e7",
               e: "01 59 f4 a0 69 6a bc 70 4f",
               b: "d2 fd ad 0d 60 46 8e 0a",
               r: "01 6a 41 98 27 82 05 3b 73"),
        Vector("limb boundary 127",
               m: "45 fc 36 79 7b c4 2f 03 68 f5 f5 c7 60 1d c9 31",
               e: "1a 6a 8b 14 e4 82 33 30 ba a4 bd 4e 9d f7 e5 4f",
               b: "09 a5 13 0a 11 55 db bc f8 2b f9 cd ac 86 20 b8",
               r: "29 8a 13 78 97 8e 8f 9b d6 1c 76 9b 68 a3 83 4e"),
        Vector("limb boundary 128",
               m: "bd 43 d0 8b 76 c0 3f ad 5d e4 e1 28 3f d3 85 63",
               e: "41 6c 04 a5 3e ed 09 02 0a 5d cc 01 e5 fe 9b 45",
               b: "39 05 46 1c e6 1e 42 c2 e7 84 92 33 36 62 52 e4",
               r: "5c 8c 36 b2 23 cb 1d 97 db 49 87 f8 f1 92 10 c6"),
        Vector("limb boundary 129",
               m: "01 b0 e9 c9 80 76 78 e4 30 3f 5e 00 3f cb 66 f3 db",
               e: "f2 3f d0 70 df c0 15 b5 2e 03 7b db 13 6e b0 e1",
               b: "01 8d 6c 28 82 c6 af f6 dd c3 e4 29 d3 84 0e 9a 11",
               r: "00 fc d0 5e 97 ed a9 6c ef 94 c7 5a e0 58 1d fa 65"),
        Vector("base 0",
               m: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 65",
               e: "05",
               b: "00",
               r: "00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00"),
        Vector("base 0, exponent 0",
               m: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 65",
               e: "00",
               b: "00",
               r: "00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01"),
        Vector("base 1",
               m: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 65",
               e: "7f ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff",
               b: "01",
               r: "00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01"),
        Vector("base 2, a run of zeros",
               m: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 65",
               e: "80 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00",
               b: "02",
               r: "a4 5a 71 6f 7a 70 c4 28 f3 fa 1c ba 09 7c 8d 34 55 c3 08 cd b4 88 ce 83 c9"),
        Vector("base m - 1, odd exponent",
               m: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 65",
               e: "03",
               b: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 64",
               r: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 64"),
        Vector("base m - 1, even exponent",
               m: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 65",
               e: "02",
               b: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 64",
               r: "00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01"),
        Vector("exponent 0",
               m: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 65",
               e: "00",
               b: "30 39",
               r: "00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01"),
        Vector("exponent 1",
               m: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 65",
               e: "01",
               b: "30 39",
               r: "00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 30 39"),
        Vector("exponent all ones",
               m: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 65",
               e: "ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff",
               b: "b8 7a e7 04 f3 40 00 2b 46 80 00 c8 2b 43 aa 9b 94 57 79 09 41 6a ea 21 e9",
               r: "95 09 a1 78 e9 d3 57 8a 25 80 76 72 54 9e b4 ef 59 d1 4e 91 ca e0 47 09 34"),
        Vector("ones at both ends, zeros between",
               m: "d2 92 ae fc 9b 21 0e 2a ac 3d 3d ce e7 e6 d8 14 67 79 57 0b c3 51 10 5a 65",
               e: "80 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01",
               b: "04 98 ce 55 a1 c8 ec 43 23 84 ec 82 fc e4 96 6b 91 21 d4 5a c0 fe a0 61 31",
               r: "21 75 22 02 a1 eb ff 0d 7a d1 d7 41 cd 0e dd 84 57 0c e4 73 a0 92 e2 35 85"),
        Vector("modulus 2^127 + 1",
               m: "80 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01",
               e: "ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff",
               b: "80 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00",
               r: "80 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00"),
        Vector("modulus 2^127 + 1",
               m: "80 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01",
               e: "ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff",
               b: "40 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01",
               r: "70 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01"),
        Vector("modulus 2^128 - 1",
               m: "ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff",
               e: "ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff",
               b: "ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff fe",
               r: "ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff fe"),
        Vector("modulus 2^128 - 1",
               m: "ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff",
               e: "ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff",
               b: "7f ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff",
               r: "ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff fd"),
        Vector("modulus 2^64 - 1",
               m: "ff ff ff ff ff ff ff ff",
               e: "ff ff ff ff ff ff ff ff",
               b: "ff ff ff ff ff ff ff fe",
               r: "ff ff ff ff ff ff ff fe"),
        Vector("modulus 2^64 - 1",
               m: "ff ff ff ff ff ff ff ff",
               e: "ff ff ff ff ff ff ff ff",
               b: "7f ff ff ff ff ff ff ff",
               r: "ff ff ff ff ff ff ff fd"),
        Vector("modulus 2^64 + 1",
               m: "01 00 00 00 00 00 00 00 01",
               e: "01 ff ff ff ff ff ff ff ff",
               b: "01 00 00 00 00 00 00 00 00",
               r: "01 00 00 00 00 00 00 00 00"),
        Vector("modulus 2^64 + 1",
               m: "01 00 00 00 00 00 00 00 01",
               e: "01 ff ff ff ff ff ff ff ff",
               b: "80 00 00 00 00 00 00 01",
               r: "00 00 00 00 00 00 00 00 02"),
        Vector("modulus 3",
               m: "03",
               e: "03",
               b: "02",
               r: "02"),
        Vector("modulus 3",
               m: "03",
               e: "03",
               b: "01",
               r: "01"),
        Vector("modulus a top limb of 1",
               m: "01 00 00 00 00 00 00 00 03",
               e: "01 ff ff ff ff ff ff ff ff",
               b: "01 00 00 00 00 00 00 00 02",
               r: "01 00 00 00 00 00 00 00 02"),
        Vector("modulus a top limb of 1",
               m: "01 00 00 00 00 00 00 00 03",
               e: "01 ff ff ff ff ff ff ff ff",
               b: "80 00 00 00 00 00 00 01",
               r: "00 f0 04 1f 4f 36 9b 74 8e"),
        Vector("zero limbs on top",
               m: "00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 20 11 35 33 e4 08 42 c1 2d",
               e: """
                   00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 02 fb 61 45 19
                   68 91 61 4d 73 6a 6c 48
                   """,
               b: "00 00 00 00 00 00 00 00 1c 09 ac b4 69 24 ba e6 40",
               r: "00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 0e 56 82 89 64 19 33 14 e3"),
        Vector("exponent longer than the modulus",
               m: "03 ec 05 35 8b d0 23 ae 2d 3e b0 d8 e2 1a 4f 6b a9",
               e: """
                   47 50 db db 8e 88 ae fb c0 9b fe fb 00 1a 1a e7 a9 f5 d8 00 54 7e 0f b0 a8 92 5b 46 4f 05 64 6c
                   af fc b5 ca 80 82 af 71 43 5a a0 5c aa 15 ea ef 14 b1 60 f7 06 5d 7e 5b b9 25 04 c5 3c bf 24 69
                   4b 76 cc af 24 b4 ba f1 9e 6c bf c8 fc 2e 8b 5c 4e 76 77 cc 81 2c 66 b2 a8 39 b7 9d cc 85 34 d7
                   64 46 3d c6 9f 70 9b 26 44 7d 0f 51 96 08 5c 04 7e 93 3a 72 8f 25 f2 09 84 3d bf 7c e0
                   """,
               b: "01 ab 97 d1 a3 ca ec d5 b0 55 f3 38 75 57 65 1e 4c",
               r: "02 f9 5a 46 83 c1 56 a8 e5 18 9d 7b 0b 48 b4 b1 2e"),
        Vector("exponent of no bytes",
               m: "03 ec 05 35 8b d0 23 ae 2d 3e b0 d8 e2 1a 4f 6b a9",
               e: "",
               b: "01 d4 a9 ad f7 85 49 eb 14 ed eb ef 2a 77 06 ee 1d",
               r: "00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01"),
    ]

    private static func value(_ bytes: [UInt8], file: StaticString = #filePath, line: UInt = #line) -> BigUInt {
        guard let value = BigUInt(bigEndian: bytes) else {
            XCTFail("\(bytes.count) bytes not taken", file: file, line: line)
            return BigUInt(0)
        }
        return value
    }

    private static func power(_ base: BigUInt, _ exponent: BigUInt, _ modulus: BigUInt) -> BigUInt? {
        BigUInt.modPow(base: base, exponent: exponent, modulus: modulus, shouldStop: { false })
    }

    /// Random bytes from a seeded generator.
    private static func bytes(_ count: Int, using generator: inout SplitMix64) -> [UInt8] {
        (0..<count).map { _ in UInt8(truncatingIfNeeded: generator.next()) }
    }

    /// An odd number of exactly `count` bytes, its top bit set.
    private static func oddModulus(bytes count: Int, using generator: inout SplitMix64) -> BigUInt {
        var bytes = bytes(count, using: &generator)
        bytes[0] |= 0x80
        bytes[count - 1] |= 1
        return value(bytes)
    }

    private static func hexOf(_ value: BigUInt?, count: Int) -> String {
        guard let value, let bytes = value.bigEndianBytes(count: count) else { return "none" }
        return hexString(bytes)
    }

    private static var isOptimised: Bool {
        var checked = false
        assert({ checked = true; return true }())
        return !checked
    }

    // MARK: The vectors

    func testTheVectorsMadeWithPythonsIntegers() {
        XCTAssertEqual(Self.vectors.count, 37)
        for vector in Self.vectors {
            let result = Self.power(Self.value(vector.b), Self.value(vector.e), Self.value(vector.m))
            XCTAssertEqual(Self.hexOf(result, count: vector.m.count), hexString(vector.r), vector.name)
            // The result has as many limbs as the modulus was given in.
            XCTAssertEqual(result?.limbs.count, max(1, (vector.m.count + 7) / 8), vector.name)
        }
    }

    func testAPowerOfAPowerDoesNotDependOnTheOrder() {
        // (g^a)^b = (g^b)^a: a check that needs no stored vector, with
        // values of a few limb counts, some with zero limbs on top.
        var generator = SplitMix64(seed: 30)
        for (size, rounds) in [(8, 6), (9, 6), (24, 4), (64, 3), (128, 2)] {
            for round in 0..<rounds {
                let m = Self.oddModulus(bytes: size, using: &generator)
                var gBytes = Self.bytes(size, using: &generator)
                gBytes[0] &= 0x7f
                let g = Self.value(gBytes)
                let room = round % 2 == 0 ? 0 : 8
                let a = Self.value([UInt8](repeating: 0, count: room) + Self.bytes(size, using: &generator))
                let b = Self.value(Self.bytes(size - 1, using: &generator))
                guard let ga = Self.power(g, a, m), let gb = Self.power(g, b, m) else {
                    return XCTFail("refused, size \(size)")
                }
                let gab = Self.power(ga, b, m)
                let gba = Self.power(gb, a, m)
                XCTAssertNotNil(gab, "size \(size)")
                XCTAssertEqual(gab, gba, "size \(size), round \(round)")
            }
        }
    }

    func testSmallPowersAgainstPlainArithmetic() {
        // Every base and exponent below 40 for a few small moduli, against
        // repeated multiplication in a machine word.
        for m: UInt64 in [3, 5, 7, 9, 15, 255, 65_535, 4_294_967_291] {
            for base: UInt64 in 0..<min(40, m) {
                var expected: UInt64 = 1 % m
                for exponent: UInt64 in 0..<40 {
                    let got = Self.power(BigUInt(base), BigUInt(exponent), BigUInt(m))
                    XCTAssertEqual(got, BigUInt(expected), "\(base) to the \(exponent) modulo \(m)")
                    expected = expected * base % m
                }
            }
        }
    }

    // MARK: What is refused, and stopping

    func testWhatModPowRefuses() {
        let one = BigUInt(1)
        // An even modulus, 0 and 1.
        for modulus: UInt64 in [0, 1, 2, 4, 1 << 40] {
            XCTAssertNil(Self.power(one, one, BigUInt(modulus)), "\(modulus)")
            XCTAssertNil(Self.power(BigUInt(0), one, BigUInt(modulus)), "\(modulus)")
        }
        // A base that is not below the modulus, also in more limbs.
        XCTAssertNil(Self.power(BigUInt(7), one, BigUInt(7)))
        XCTAssertNil(Self.power(BigUInt(8), one, BigUInt(7)))
        XCTAssertNil(Self.power(Self.value(hex("01 00 00 00 00 00 00 00 00")), one, BigUInt(7)))
        // The same modulus with zero limbs on top is taken, and the result
        // has as many limbs.
        let padded = Self.value(hex("00 00 00 00 00 00 00 00 00 07"))
        XCTAssertEqual(Self.power(BigUInt(6), BigUInt(2), padded), BigUInt(1))
        XCTAssertEqual(Self.power(BigUInt(6), BigUInt(2), padded)?.limbs.count, 2)
        XCTAssertEqual(Self.power(BigUInt(6), BigUInt(2), BigUInt(7))?.limbs.count, 1)
    }

    func testStopIsAskedOnceForEveryFourBitsOfTheExponent() {
        let m = Self.value(hex("ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff 61"))
        let e = Self.value(hex("00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 05"))
        // Already set: nothing comes back.
        XCTAssertNil(BigUInt.modPow(base: BigUInt(3), exponent: e, modulus: m, shouldStop: { true }))
        // Asked once for each of the 32 digits of two limbs, whatever the
        // digits are, and never again after it said stop.
        var asked = 0
        XCTAssertNotNil(BigUInt.modPow(base: BigUInt(3), exponent: e, modulus: m,
                                       shouldStop: { asked += 1; return false }))
        XCTAssertEqual(asked, 32)
        asked = 0
        XCTAssertNil(BigUInt.modPow(base: BigUInt(3), exponent: e, modulus: m,
                                    shouldStop: { asked += 1; return asked == 7 }))
        XCTAssertEqual(asked, 7)
    }

    // MARK: Bytes

    func testBytesInAndOut() {
        var generator = SplitMix64(seed: 64)
        // Lengths that are not a multiple of 8, and some that are.
        for count in [1, 2, 3, 5, 7, 8, 9, 15, 16, 17, 23, 31, 33, 63, 64, 65, 255, 511, 512] {
            let bytes = Self.bytes(count, using: &generator)
            let value = Self.value(bytes)
            XCTAssertEqual(value.limbs.count, (count + 7) / 8, "\(count)")
            XCTAssertEqual(value.bigEndianBytes(count: count), bytes, "\(count)")
            // Left padding: zero bytes in front, the value the same.
            XCTAssertEqual(value.bigEndianBytes(count: count + 3), [0, 0, 0] + bytes, "\(count)")
            if count + 3 <= BigUInt.maximumByteCount {
                XCTAssertEqual(Self.value([0, 0, 0] + bytes), value, "\(count)")
            }
        }
        // A value that does not fit in fewer bytes than it needs.
        let wide = Self.value(hex("00 00 01 02 03"))
        XCTAssertEqual(wide.bigEndianBytes(count: 3), hex("01 02 03"))
        XCTAssertNil(wide.bigEndianBytes(count: 2))
        XCTAssertNil(wide.bigEndianBytes(count: -1))
        XCTAssertEqual(BigUInt(0).bigEndianBytes(count: 0), [])
        XCTAssertEqual(BigUInt(0).bigEndianBytes(count: 2), [0, 0])
        XCTAssertNil(BigUInt(1).bigEndianBytes(count: 0))
        // 512 bytes are taken and 513 are not; no bytes is zero.
        XCTAssertNotNil(BigUInt(bigEndian: [UInt8](repeating: 0xff, count: 512)))
        XCTAssertNil(BigUInt(bigEndian: [UInt8](repeating: 0, count: 513)))
        XCTAssertEqual(BigUInt(bigEndian: [UInt8]())?.isZero, true)
        XCTAssertEqual(BigUInt(bigEndian: [UInt8]())?.limbs.count, 1)
        // Any collection of bytes, a slice included.
        let slice = hex("aa 01 02 bb")[1...2]
        XCTAssertEqual(BigUInt(bigEndian: slice), BigUInt(0x0102))
    }

    func testWhatAValueSaysAboutItself() {
        XCTAssertTrue(BigUInt(0).isZero)
        XCTAssertTrue(Self.value([0, 0, 0, 0, 0, 0, 0, 0, 0]).isZero)
        XCTAssertFalse(Self.value([1, 0, 0, 0, 0, 0, 0, 0, 0]).isZero)
        XCTAssertTrue(BigUInt(3).isOdd)
        XCTAssertFalse(BigUInt(4).isOdd)
        XCTAssertEqual(BigUInt(0).bitWidth, 0)
        XCTAssertEqual(BigUInt(1).bitWidth, 1)
        XCTAssertEqual(BigUInt(0x80).bitWidth, 8)
        XCTAssertEqual(BigUInt(UInt64.max).bitWidth, 64)
        XCTAssertEqual(Self.value(hex("01 00 00 00 00 00 00 00 00")).bitWidth, 65)
        XCTAssertEqual(Self.value(hex("00 00 00 00 00 00 00 00 00 80")).bitWidth, 8)
    }

    func testComparingAndSubtracting() {
        let small = BigUInt(5)
        let padded = Self.value(hex("00 00 00 00 00 00 00 00 00 00 05"))
        let big = Self.value(hex("01 00 00 00 00 00 00 00 00"))
        // By value, whatever the number of limbs.
        XCTAssertEqual(small, padded)
        XCTAssertFalse(small < padded)
        XCTAssertFalse(padded < small)
        XCTAssertTrue(small < big)
        XCTAssertFalse(big < small)
        XCTAssertTrue(padded < big)
        XCTAssertNotEqual(small, big)
        // The highest limb decides, then the next.
        XCTAssertTrue(Self.value(hex("01 00 00 00 00 00 00 00 ff")) < Self.value(hex("01 00 00 00 00 00 00 01 00")))
        XCTAssertFalse(Self.value(hex("02 00 00 00 00 00 00 00 00")) < Self.value(hex("01 ff ff ff ff ff ff ff ff")))
        // Subtraction keeps the number of limbs, and borrows across them.
        XCTAssertEqual(big.subtracting(1)?.bigEndianBytes(count: 9), hex("00 ff ff ff ff ff ff ff ff"))
        XCTAssertEqual(big.subtracting(1)?.limbs.count, 2)
        XCTAssertEqual(small.subtracting(5), BigUInt(0))
        XCTAssertNil(small.subtracting(6))
        XCTAssertNil(BigUInt(0).subtracting(1))
        XCTAssertEqual(padded.subtracting(2)?.limbs.count, 2)
    }

    // MARK: Secrets

    func testAWipedValueIsZeroWhereItLies() {
        var secret = Self.value(hex("01 23 45 67 89 ab cd ef 0f ed cb a9 87 65 43 21"))
        let address = secret.limbs.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress) }
        secret.wipe()
        XCTAssertTrue(secret.isZero)
        XCTAssertEqual(secret.limbs.count, 2)
        XCTAssertEqual(secret.limbs.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress) }, address,
                       "wiped in place, not in a copy")
    }

    func testAValueNeverShowsItsDigits() {
        let value = Self.value(hex("de ad be ef 01 23 45 67 89"))
        let low = String(UInt64(0xadbe_ef01_2345_6789))
        for text in [value.description, value.debugDescription, String(describing: value), String(reflecting: value)] {
            XCTAssertFalse(text.lowercased().contains("dead"), text)
            XCTAssertFalse(text.contains(low), text)
            XCTAssertFalse(text.contains("222"), text)
        }
        XCTAssertTrue(Mirror(reflecting: value).children.isEmpty)
        var dumped = ""
        dump(value, to: &dumped)
        XCTAssertFalse(dumped.contains(low), dumped)
    }

    // MARK: Time

    /// One power at 2,048 bits with an exponent of full length, as a login
    /// at that key size makes two of. The package cannot turn the optimiser
    /// on for this code (that would need an unsafe flag), so this is how
    /// long it takes in an unoptimised build too, where it has to stay below
    /// a second, the limit of the client's design. The figure is printed so
    /// that the log of a continuous integration run carries it.
    ///
    /// It is the time this thread computed, not the time that passed, and the
    /// best of up to five runs: a shared machine that stops for seconds says
    /// nothing about this code, and code that is too slow is so every time.
    func testAnUnoptimisedBuildIsStillFast() {
        var generator = SplitMix64(seed: 2_048)
        let m = Self.oddModulus(bytes: 256, using: &generator)
        let base = Self.value(Self.bytes(255, using: &generator))
        let exponent = Self.value(Self.bytes(256, using: &generator))
        var seconds = Double.infinity
        for _ in 0..<5 where seconds >= 1.0 {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let result = Self.power(base, exponent, m)
            seconds = min(seconds, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9)
            XCTAssertNotNil(result)
        }
        print("BigUInt: one power at 2,048 bits took \(String(format: "%.1f", seconds * 1_000)) ms "
            + "(\(Self.isOptimised ? "optimised" : "not optimised"))")
        XCTAssertLessThan(seconds, 1.0)
    }

    /// The power in an optimised build, at three sizes, with an exponent of
    /// full length, against the limits of the client's design for the first two
    /// and of our own for the third. Runs only with `PLUSRFB_BENCH=1`, and
    /// holds its limits only in an optimised build; docs/benchmarks.md has
    /// the command and the last figures.
    func testThePowerInAnOptimisedBuild() throws {
        guard ProcessInfo.processInfo.environment["PLUSRFB_BENCH"] == "1" else {
            throw XCTSkip("PLUSRFB_BENCH is not 1: the timings are taken by hand.")
        }
        var generator = SplitMix64(seed: 4_096)
        for (bits, limit) in [(1_024, 0.010), (2_048, 0.040), (4_096, 0.200)] {
            let m = Self.oddModulus(bytes: bits / 8, using: &generator)
            let base = Self.value(Self.bytes(bits / 8 - 1, using: &generator))
            let exponent = Self.value(Self.bytes(bits / 8, using: &generator))
            var times: [Double] = []
            for _ in 0..<15 {
                let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                XCTAssertNotNil(Self.power(base, exponent, m))
                times.append(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e9)
            }
            let median = times.sorted()[times.count / 2]
            print("login-row: | BigUInt.modPow, \(bits) bits, exponent of full length | "
                + "\(String(format: "%.2f", median * 1_000)) ms | \(String(format: "%.0f", limit * 1_000)) ms |")
            if Self.isOptimised { XCTAssertLessThan(median, limit, "\(bits) bits") }
        }
    }
}
