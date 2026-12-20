import Foundation
import CryptoKit

enum FlashError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        }
    }
}

enum Flash {
    static let chips = ["Auto detect", "ESP32", "ESP32-S2", "ESP32-S3", "ESP32-C2",
                        "ESP32-C3", "ESP32-C5", "ESP32-C6", "ESP32-C61", "ESP32-H2",
                        "ESP32-H21", "ESP32-H4", "ESP32-P4", "ESP32-E22", "ESP32-S31", "ESP8266"]

    static func chipID(_ name: String) -> String {
        name == chips[0] ? "auto" : name.lowercased().replacingOccurrences(of: "-", with: "")
    }

    static func number(_ text: String) -> Int? {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hex = token.hasPrefix("0x")
        let digits = hex ? String(token.dropFirst(2)) : token
        guard digits.allSatisfy({ $0.isHexDigit }), let n = UInt32(digits, radix: hex ? 16 : 10) else { return nil }
        return Int(n)
    }

    // esptool takes byte counts for read-flash. Flash labels use binary multiples.
    static func readSize(_ text: String) throws -> String {
        var token = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if token == "ALL" { return "ALL" }
        var multiplier = 1
        if token.hasSuffix("MB") || token.hasSuffix("KB") {
            multiplier = token.hasSuffix("MB") ? 1 << 20 : 1 << 10
            token.removeLast(2)
        }
        guard let value = number(token), value > 0, value * multiplier <= UInt32.max else {
            throw FlashError.invalid("Enter ALL, a size like 4MB, or a positive byte count in decimal or hex.")
        }
        return String(value * multiplier)
    }

    static func offset(_ text: String, count: Int) throws -> String {
        guard let start = number(text), count > 0, count <= (1 << 32) - start else {
            throw FlashError.invalid("The file and offset must fit the flash address range. Use 0x0 for a full backup.")
        }
        return "0x" + String(start, radix: 16)
    }

    static func isUSB(_ path: String) -> Bool {
        let name = path.lowercased()
        return ["usb", "slab", "cp210", "wch", "ch34", "ch91", "ftdi"].contains(where: name.contains)
    }

    static func selectPort(_ ports: [String], previous: String?) -> String? {
        if let previous { return ports.contains(previous) ? previous : nil }
        let usb = ports.filter(isUSB)
        return usb.count == 1 ? usb[0] : nil
    }
}

enum ToolTask: String {
    case check = "version", probe = "flash-id", read = "read-flash"
    case write = "write-flash", verify = "verify-flash"

    var title: String {
        switch self {
        case .check: return "Check esptool"
        case .probe: return "Probe flash"
        case .read: return "Read firmware"
        case .write: return "Write firmware"
        case .verify: return "Verify firmware"
        }
    }
}

struct Connection {
    let port: String
    var chip = "auto"
    var baud = "460800"
    var before = "default-reset"
    var after = "hard-reset"
    var noStub = false
    var verbose = false

    func arguments(_ task: ToolTask, operands: [String] = []) -> [String] {
        if task == .check { return [task.rawValue] }
        var args = ["--chip", chip, "--port", port, "--baud", baud,
                    "--before", before, "--after", after, "--connect-attempts", "7"]
        if noStub { args.append("--no-stub") }
        // Serial traces during a transfer include the actual flash contents.
        if verbose { args.append(task == .probe ? "--trace" : "--verbose") }
        return args + [task.rawValue] + operands
    }
}

struct ToolOutput {
    private static let percent = try! NSRegularExpression(pattern: #"(?<![\d.])(\d{1,3}(?:\.\d+)?)\s*%"#)
    private(set) var chip: String?
    private(set) var capacity: Int?
    private(set) var verified = false
    private(set) var lastError: String?
    private(set) var progress: Double?

    // Only parse complete lines. Hex trace data and paths may also contain percent signs.
    mutating func consume(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("Connected to "), let name = trimmed.split(separator: " ").dropFirst(2).first,
           Flash.chips.contains(String(name)) {
            chip = String(name)
        } else if trimmed.hasPrefix("Detected flash size:") {
            let size = String(trimmed.dropFirst("Detected flash size:".count))
            capacity = (try? Flash.readSize(size)).flatMap(Int.init)
        } else if trimmed.hasPrefix("Reading from ") || trimmed.hasPrefix("Writing at ") {
            if let match = Self.percent.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let range = Range(match.range(at: 1), in: trimmed), let n = Double(trimmed[range]), n <= 100 {
                progress = n
            }
        } else if trimmed == "Hash of data verified." || trimmed.hasPrefix("Verification successful") {
            verified = true
        } else if trimmed.localizedCaseInsensitiveContains("error:") || trimmed.hasPrefix("A fatal error") {
            lastError = trimmed
        }
    }
}

struct FirmwareImage {
    private(set) var url: URL
    let count: Int
    let digest: String

    init(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= 1 << 32 else {
            throw FlashError.invalid("Choose a nonempty firmware file.")
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = SHA256()
        var bytes = 0
        while let data = try input.read(upToCount: 1 << 20), !data.isEmpty {
            if bytes == 0 && data.first == 0x3a && data.count >= 11 &&
                data.dropFirst().prefix(10).allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) {
                throw FlashError.invalid("This looks like Intel HEX. Select a raw .bin image with a known offset.")
            }
            hash.update(data: data)
            bytes += data.count
        }
        guard bytes == size else { throw FlashError.invalid("The firmware file changed while being read.") }
        self.url = url
        count = size
        digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    mutating func publish(at destination: URL) throws {
        // Both paths are on the same volume. Never replace a file created during the read.
        guard renamex_np(url.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        url = destination
    }
}

struct Backup {
    let destination: URL
    let temporary: URL
    let size: String

    init(destination: URL, size: String) throws {
        guard destination.pathExtension.lowercased() == "bin" else {
            throw FlashError.invalid("Choose a file name ending in .bin.")
        }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw FlashError.invalid("A file with that name already exists. Choose a new name to keep both backups.")
        }
        self.size = try Flash.readSize(size)
        self.destination = destination
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        temporary = directory.appendingPathComponent(".esp32-\(UUID().uuidString).partial")
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil,
                                             attributes: [.posixPermissions: 0o600]) else {
            throw FlashError.invalid("Cannot create a backup in this folder. Choose a writable folder.")
        }
    }

    func discard() { try? FileManager.default.removeItem(at: temporary) }

    func finish(capacity: Int?) throws -> FirmwareImage {
        let expected = size == "ALL" ? capacity : Int(size)
        var image = try FirmwareImage(temporary)
        guard let expected, image.count == expected else {
            throw FlashError.invalid("The backup size could not be confirmed. Check Probe Flash and retry with the known size.")
        }
        try image.publish(at: destination)
        return image
    }
}
