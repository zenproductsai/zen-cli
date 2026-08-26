// swift-tools-version:5.9
import PackageDescription

// `zen` — the cross-platform command-line client for Zen Passwords (category 7).
//
// It decrypts an exported Zen encrypted backup locally: password -> derive key -> unwrap the DEK ->
// open each item. No server, no Keychain, no CloudKit, no Secure Enclave.
//
// The decryption core (`ZenVaultKit.ZenVaultCrypto`) reuses the app's EXACT primitives: the same
// Argon2Swift the app depends on, the same Argon2id params (t=3, 64 MiB, p=4 for marker 3), the same
// AES-GCM combined format, the same `zpaad1:` AAD and 256-byte padding container. It is validated
// against a golden backup exported by the app's own crypto (Tests/.../Fixtures), so the two can never
// silently diverge. macOS first (CryptoKit); Linux/Windows swap CryptoKit for swift-crypto next.
let package = Package(
    name: "zen",
    platforms: [.macOS(.v13)],
    dependencies: [
        // The shared vault core. Key derivation and sealing live in ONE place that the app and this
        // CLI both depend on, rather than a copy each. The copy that used to live in
        // Sources/ZenVaultKit/ZenVaultCrypto.swift had silently fallen two KDF tiers behind the app.
        //
        // Deliberately the PUBLISHED package rather than ../ZenVaultCore: this repo is public, and a
        // relative path would resolve only on a machine that also has the private repo beside it, so
        // every clone would fail to build.
        //
        // By BRANCH rather than the v0.1.0 tag, and not by choice. SwiftPM refuses a stable-version
        // requirement on a package that itself depends on an unstable one, and zen-vault-core depends
        // on Argon2Swift by branch. Argon2Swift's own 1.0.4 tag cannot be used either, because it
        // depends on phc-winner-argon2 by branch. The chain is unstable at the bottom, so everything
        // above it must be too. The tag still exists as a marker of what was first published.
        // Fixing this properly means forking Argon2Swift to pin its own dependency, which is a
        // decision about maintaining a fork of a crypto library, not a packaging tweak.
        .package(url: "https://github.com/zenproductsai/zen-vault-core.git", branch: "main"),
        // Same branch the app resolves, so the CLI's Argon2 is byte-identical. Argon2Swift's own tag
        // depends on a branch, which SwiftPM refuses to merge with a stable pin.
        .package(url: "https://github.com/tmthecoder/Argon2Swift", branch: "main"),
        // swift-crypto gives the same AES-GCM / HKDF API as CryptoKit but also builds on Linux/Windows,
        // so the decryption core is cross-platform.
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0")
    ],
    targets: [
        .target(name: "ZenVaultKit", dependencies: [
            .product(name: "ZenVaultCore", package: "zen-vault-core"),
            .product(name: "Argon2Swift", package: "Argon2Swift"),
            .product(name: "Crypto", package: "swift-crypto")
        ]),
        .executableTarget(name: "zen", dependencies: [
            "ZenVaultKit",
            .product(name: "Crypto", package: "swift-crypto")
        ]),
        .testTarget(name: "ZenVaultKitTests", dependencies: ["ZenVaultKit"])
    ]
)
