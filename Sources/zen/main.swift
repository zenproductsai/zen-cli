import Crypto
import Foundation
import ZenVaultKit

// `zen` — local, serverless command-line access to a Zen Passwords encrypted backup.
// Everything runs on this machine; no vault data is ever uploaded.

let version = "0.2.0"

func printUsage() {
    print("""
    zen \(version)
    Local, serverless access to a Zen Passwords encrypted backup. No data leaves your machine.

    USAGE:
      zen inspect <backup.json>              Non-sensitive summary (no decryption)
      zen list <backup.json>                 List logins (asks for your master password)
      zen get <query> <backup.json>          Copy a matching login's password to the clipboard
      zen --help

    OPTIONS:
      --password-stdin   Read the master password from stdin instead of prompting
      --show             Print the password to stdout instead of copying (use with care)
      --secret-key KEY   For a vault with a Secret Key. Omit it and you will be prompted.
    """)
}

func readPassword(fromStdin: Bool) -> String {
    if fromStdin {
        return readLine(strippingNewline: true) ?? ""
    }
    guard let raw = getpass("Master password: ") else { return "" }
    return String(cString: raw)
}

@discardableResult
func copyToClipboard(_ text: String) -> Bool {
    #if os(macOS)
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/pbcopy")
    let pipe = Pipe()
    task.standardInput = pipe
    do {
        try task.run()
        pipe.fileHandleForWriting.write(Data(text.utf8))
        pipe.fileHandleForWriting.closeFile()
        task.waitUntilExit()
        return task.terminationStatus == 0
    } catch { return false }
    #else
    return false
    #endif
}

/// Unwraps the DEK, asking for the Secret Key only if the vault actually uses one. Trying without it
/// first means an ordinary vault never sees an extra prompt.
func openVault(_ backup: ZenBackup) throws -> SymmetricKey {
    let password = readPassword(fromStdin: passwordFromStdin)
    do {
        return try ZenVaultCrypto.unwrapDEK(masterPassword: password, backup: backup, secretKey: secretKey)
    } catch ZenVaultCrypto.DecryptError.needsSecretKey {
        guard let key = secretKeyPrompting() else { throw ZenVaultCrypto.DecryptError.needsSecretKey }
        return try ZenVaultCrypto.unwrapDEK(masterPassword: password, backup: backup, secretKey: key)
    }
}

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(code)
}

var args = Array(CommandLine.arguments.dropFirst())
let passwordFromStdin = args.contains("--password-stdin")
let showPassword = args.contains("--show")

// A Secret Key vault (marker 4) needs the Key as well as the password. Taken as a flag value, or
// prompted for without echo, the same way the password is. Never read from the environment: that
// would put it in the shell history and the process list.
var secretKey: String? = nil
if let i = args.firstIndex(of: "--secret-key") {
    guard i + 1 < args.count else { fail("--secret-key needs a value", code: 2) }
    secretKey = args[i + 1]
    args.removeSubrange(i ... (i + 1))
}
args.removeAll { $0 == "--password-stdin" || $0 == "--show" }

/// Prompts once for the Secret Key if the vault turns out to need one and none was supplied.
func secretKeyPrompting() -> String? {
    if let secretKey { return secretKey }
    guard isatty(STDIN_FILENO) == 1 else { return nil }
    guard let raw = getpass("Secret Key (from your Emergency Kit): ") else { return nil }
    let typed = String(cString: raw)
    return typed.isEmpty ? nil : typed
}

guard let command = args.first else { printUsage(); exit(2) }

switch command {
case "--help", "-h", "help":
    printUsage()

case "--version":
    print("zen \(version)")

case "inspect":
    guard args.count >= 2 else { fail("usage: zen inspect <backup.json>", code: 2) }
    do {
        let backup = try ZenBackupReader.load(contentsOf: URL(fileURLWithPath: args[1]))
        print(backup.summary())
    } catch { fail("\(error)", code: 1) }

case "list":
    guard args.count >= 2 else { fail("usage: zen list <backup.json>", code: 2) }
    do {
        let backup = try ZenBackupReader.load(contentsOf: URL(fileURLWithPath: args[1]))
        let dek = try openVault(backup)
        let items = try ZenVaultCrypto.openItems(backup: backup, dek: dek)
        if items.isEmpty {
            print("This backup has no items.")
        } else {
            for item in items {
                let detail = item.username ?? item.typeRaw
                print("\(item.displayName)\t\(detail)")
            }
        }
    } catch { fail("\(error)", code: 1) }

case "get":
    guard args.count >= 3 else { fail("usage: zen get <query> <backup.json>", code: 2) }
    let query = args[1].lowercased()
    do {
        let backup = try ZenBackupReader.load(contentsOf: URL(fileURLWithPath: args[2]))
        let dek = try openVault(backup)
        let items = try ZenVaultCrypto.openItems(backup: backup, dek: dek)
        let matches = items.filter {
            $0.title.lowercased().contains(query)
                || ($0.url?.lowercased().contains(query) ?? false)
                || ($0.username?.lowercased().contains(query) ?? false)
        }
        guard let item = matches.first else { fail("no item matches '\(args[1])'", code: 4) }
        if matches.count > 1 {
            FileHandle.standardError.write(Data("note: \(matches.count) matches; using \(item.displayName)\n".utf8))
        }
        guard let secret = item.secret else { fail("'\(item.displayName)' has no copyable secret (type: \(item.typeRaw))", code: 6) }
        if showPassword {
            print(secret)
        } else if copyToClipboard(secret) {
            print("Secret for \(item.displayName) copied to the clipboard.")
        } else {
            fail("could not copy to the clipboard; re-run with --show to print instead", code: 5)
        }
    } catch { fail("\(error)", code: 1) }

default:
    fail("unknown command '\(command)'", code: 2)
}
