import Foundation

private var checks = 0
func expect(_ ok: @autoclosure () throws -> Bool, _ label: String) rethrows {
    if try !ok() { fatalError(label) }
    checks += 1
}
func rejects(_ label: String, _ fn: () throws -> Void) {
    do {
        try fn()
        fatalError("Unexpectedly accepted \(label)")
    } catch { checks += 1 }
}

try expect(Flash.readSize(" all ") == "ALL", "automatic capacity")
try expect(Flash.readSize("4MB") == "4194304", "megabyte conversion")
try expect(Flash.readSize(" 512 kb ") == "524288", "kilobyte conversion")
try expect(Flash.readSize("0X200000") == "2097152", "hex size")
for value in ["", "0", "-1", "0x", "--force", "0x-1", "99999999999999999MB", "32.1"] {
    rejects(value) { _ = try Flash.readSize(value) }
}
try expect(Flash.offset("4096", count: 16) == "0x1000", "decimal offset")
try expect(Flash.offset("0x0", count: 1) == "0x0", "full backup offset")
for offset in ["-1", "0x-1", "0xffffffff", "0x100000000"] {
    rejects(offset) { _ = try Flash.offset(offset, count: 2) }
}

let uart = "/dev/cu.usbserial-A"
let usb = "/dev/cu.usbmodem-B"
expect(Flash.selectPort([uart, usb], previous: nil) == nil, "ambiguous device")
expect(Flash.selectPort([uart, usb], previous: usb) == usb, "keep selection")
expect(Flash.selectPort([usb], previous: uart) == nil, "do not switch to another board")
expect(Flash.selectPort(["/dev/cu.Other", uart], previous: nil) == uart, "unique USB")
expect(Flash.selectPort(["/dev/cu.Other"], previous: nil) == nil, "ignore unrelated serial")

let connection = Connection(port: uart, noStub: true, verbose: true)
expect(connection.arguments(.check) == ["version"], "no serial I/O during check")
expect(connection.arguments(.probe).suffix(2) == ["--trace", "flash-id"], "trace probe")
for task in [ToolTask.read, .write, .verify] {
    let args = connection.arguments(task, operands: ["0x0", "/tmp/File with spaces.bin"])
    expect(args.suffix(4) == ["--verbose", task.rawValue, "0x0", "/tmp/File with spaces.bin"], "raw arguments")
    expect(!args.contains("--trace") && !args.contains("--force") && !args.contains("--erase-all"), "safe defaults")
}
var output = ToolOutput()
output.consume("Connected to ESP32-S3 on /dev/cu.usbmodem-B:")
output.consume("Detected flash size: 8MB")
expect(output.chip == "ESP32-S3" && output.capacity == 8388608, "detected chip and size")
expect(Flash.chipID("ESP32-S3") == "esp32s3", "explicit chip")
output.consume("Reading from 0x00008192 [====    ]  38.7% 823 B")
expect(output.progress == 38.7, "read progress")
output.consume("Writing at 0x0000ffff... (93 %)")
output.consume("TRACE /tmp/100% done.bin")
expect(output.progress == 93, "progress unaffected by unrelated data")
output.consume("Hash of data verified.")
expect(output.verified, "verification")
output.consume("A fatal error occurred: device missing")
expect(output.lastError?.contains("device missing") == true, "failure details")

func testBackups() throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: folder) }
    let file = folder.appendingPathComponent("my backup.bin")
    let bytes = Data("abc".utf8)
    let first = try Backup(destination: file, size: "ALL")
    try bytes.write(to: first.temporary)
    let image = try first.finish(capacity: 3)
    expect(image.url == file && image.count == 3, "saved image")
    expect(image.digest == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "SHA-256")
    rejects("overwrite") { _ = try Backup(destination: file, size: "ALL") }
    rejects("folder") { _ = try FirmwareImage(folder) }
    let second = folder.appendingPathComponent("other.bin")
    let partial = try Backup(destination: second, size: "4MB")
    rejects("empty file") { _ = try FirmwareImage(partial.temporary) }
    try bytes.write(to: partial.temporary)
    rejects("truncated read") { _ = try partial.finish(capacity: nil) }
    partial.discard()
    expect(!files.fileExists(atPath: partial.temporary.path) && !files.fileExists(atPath: second.path), "discard partial")
    let race = try Backup(destination: second, size: "3")
    try bytes.write(to: race.temporary)
    try Data("original".utf8).write(to: second)
    rejects("late collision") { _ = try race.finish(capacity: nil) }
    race.discard()
    try expect(Data(contentsOf: second) == Data("original".utf8), "protect later file")
    try expect(Data(contentsOf: file) == bytes, "protect old backup")
}
try testBackups()

// Exercise the same async runner used by the app without opening a serial port.
func simulate(_ script: String, cancel: Bool = false) throws -> ([String], Termination) {
    var result: Termination?
    var log = [String]()
    let runner = ToolRunner()
    try runner.start(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script],
                     output: { log.append(contentsOf: $0) }, completion: { result = $0 })
    if cancel { runner.cancel() }
    let deadline = Date().addingTimeInterval(5)
    while result == nil && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
    guard let result else { fatalError("process did not finish") }
    expect(runner.cancelled == cancel, "cancellation state")
    return (log, result)
}
let (log, status) = try simulate(#"printf 'Reading fr'; printf 'om 0x123 5.2%%\r'; printf 'last error' >&2; exit 2"#)
expect(log == ["Reading from 0x123 5.2%", "last error"], "merged log and unterminated last line")
expect(!status.success && status.description == "exit code 2", "exit status")
let (_, stopped) = try simulate("exec /bin/sleep 3", cancel: true)
expect(stopped.reason == .uncaughtSignal && stopped.code == 15, "SIGTERM")
let (_, ok) = try simulate("exit 0")
expect(ok.success, "normal exit")
print("\(checks) checks passed")
