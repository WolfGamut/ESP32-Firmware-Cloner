import Cocoa
import UniformTypeIdentifiers

private let appName = "ESP32 Firmware Cloner"

private struct ResetChoice {
    let title: String
    let value: String
}

private final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private let portPopup = NSPopUpButton()
    private let chipPopup = NSPopUpButton()
    private let baudPopup = NSPopUpButton()
    private let beforePopup = NSPopUpButton()
    private let afterPopup = NSPopUpButton()
    private let readSizeCombo = NSComboBox()
    private let outputPathField = NSTextField()
    private let writeFileField = NSTextField()
    private let offsetField = NSTextField()
    private let noStubCheckbox = NSButton(checkboxWithTitle: "No stub", target: nil, action: nil)
    private let verboseCheckbox = NSButton(checkboxWithTitle: "Verbose log", target: nil, action: nil)
    private let eraseAllCheckbox = NSButton(checkboxWithTitle: "Erase whole chip first", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "Ready")
    private let toolLabel = NSTextField(labelWithString: "Checking esptool...")
    private let progress = NSProgressIndicator()
    private let progressLabel = NSTextField(labelWithString: "")
    private let logView = NSTextView()
    private var controls: [NSControl] = []
    private var deviceButtons: [NSButton] = []
    private var cancelButton: NSButton!
    private var portTimer: Timer?
    private var ports: [String] = []
    private var helperReady = false
    private var runner: ToolRunner?
    private var task: ToolTask?
    private var activity: NSObjectProtocol?
    private var output = ToolOutput()
    private var lastBackup: (image: FirmwareImage, chip: String?)?
    private var quitAfterCancel = false

    private let beforeChoices: [ResetChoice] = [
        ResetChoice(title: "Auto reset before", value: "default-reset"),
        ResetChoice(title: "USB reset before", value: "usb-reset"),
        ResetChoice(title: "Manual boot before", value: "no-reset"),
        ResetChoice(title: "No sync reset", value: "no-reset-no-sync")
    ]

    private let afterChoices: [ResetChoice] = [
        ResetChoice(title: "Hard reset after", value: "hard-reset"),
        ResetChoice(title: "Soft reset after", value: "soft-reset"),
        ResetChoice(title: "Stay in bootloader", value: "no-reset")
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        makeMenu()
        buildWindow()
        refreshPorts()
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let saved = UserDefaults.standard.url(forKey: "backupDirectory")
        nextBackup(in: saved ?? desktop)
        checkTool()
        portTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.refreshPorts()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard runner != nil else { return true }
        requestQuit()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard runner != nil else { return .terminateNow }
        requestQuit()
        return .terminateCancel
    }

    private func requestQuit() {
        guard !quitAfterCancel, let active = runner else { return }
        if task != .check && !confirmStop(quitting: true) { return }
        guard runner === active else { return }
        quitAfterCancel = true
        stop()
    }

    private func makeMenu() {
        let menu = NSMenu()
        let appMenu = NSMenu()
        menu.addItem(withTitle: appName, action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: "About \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenu(title: "File")
        menu.addItem(withTitle: "File", action: nil, keyEquivalent: "").submenu = file
        file.addItem(withTitle: "Open Firmware...", action: #selector(chooseWriteFile), keyEquivalent: "o")
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = menu
    }

    private func buildWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 864, height: 678),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = appName
        window.contentMinSize = NSSize(width: 790, height: 598)
        window.center()
        window.delegate = self
        window.setFrameAutosaveName("ClonerWindow")
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        guard let content = window.contentView else { return }
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18)
        ])

        let check = button("Check esptool", #selector(checkTool))
        toolLabel.textColor = .secondaryLabelColor
        let title = NSTextField(labelWithString: "Device")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        let header = row([title, spacer(), toolLabel, check])
        let sections = [header, connectionView(), section("Read from device"), readView(),
                        section("Write to device"), writeView(), section("Activity"), logArea()]
        for view in sections {
            root.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        }
        controls += [portPopup, chipPopup, baudPopup, beforePopup, afterPopup, readSizeCombo, outputPathField,
                     writeFileField, offsetField, noStubCheckbox, verboseCheckbox, eraseAllCheckbox]
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func button(_ title: String, _ action: Selector, device: Bool = false) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        controls.append(button)
        if device { deviceButtons.append(button) }
        return button
    }

    private func row(_ views: [NSView], label: String? = nil) -> NSStackView {
        var items = views
        if let label {
            let field = NSTextField(labelWithString: label)
            field.textColor = .secondaryLabelColor
            field.widthAnchor.constraint(equalToConstant: 96).isActive = true
            items.insert(field, at: 0)
        }
        let stack = NSStackView(views: items)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 9
        return stack
    }

    private func column(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    private func section(_ title: String) -> NSView {
        let text = NSTextField(labelWithString: title)
        text.font = .systemFont(ofSize: 15, weight: .semibold)
        let separator = NSBox()
        separator.boxType = .separator
        separator.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return row([text, separator])
    }

    private func spacer() -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        return spacer
    }

    private func connectionView() -> NSView {
        portPopup.target = self
        portPopup.action = #selector(portChanged)
        portPopup.setContentHuggingPriority(.init(1), for: .horizontal)
        portPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        portPopup.cell?.lineBreakMode = .byTruncatingMiddle
        chipPopup.addItems(withTitles: Flash.chips)
        baudPopup.addItems(withTitles: ["115200", "230400", "460800", "921600", "1500000"])
        baudPopup.selectItem(withTitle: "460800")
        beforePopup.addItems(withTitles: beforeChoices.map(\.title))
        afterPopup.addItems(withTitles: afterChoices.map(\.title))
        beforePopup.toolTip = "Manual boot leaves the BOOT and RESET sequence to you."
        afterPopup.toolTip = "Choose whether to restart the device after the operation."
        noStubCheckbox.toolTip = "Use only the ROM bootloader. Some commands may be unavailable."
        verboseCheckbox.toolTip = "Detailed transfer logs and low-level serial trace during Probe Flash."
        let refresh = button("Refresh", #selector(refreshPorts))
        let probe = button("Probe Flash", #selector(probeFlash), device: true)
        return column([
            row([portPopup, refresh, probe], label: "Serial port"),
            row([chipPopup, NSTextField(labelWithString: "Baud"), baudPopup, spacer(), noStubCheckbox, verboseCheckbox], label: "Chip"),
            row([beforePopup, afterPopup, spacer()], label: "Reset")
        ])
    }

    private func configurePath(_ field: NSTextField, placeholder: String) {
        field.placeholderString = placeholder
        field.lineBreakMode = .byTruncatingMiddle
        field.setContentHuggingPriority(.init(1), for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    private func readView() -> NSView {
        readSizeCombo.addItems(withObjectValues: ["ALL", "1MB", "2MB", "4MB", "8MB", "16MB", "32MB", "64MB", "128MB"])
        readSizeCombo.stringValue = "ALL"
        readSizeCombo.widthAnchor.constraint(equalToConstant: 110).isActive = true
        readSizeCombo.toolTip = "ALL reads the detected capacity. A specific size reads only that range from address zero."
        configurePath(outputPathField, placeholder: "Backup destination (.bin)")
        let choose = button("Choose...", #selector(chooseOutputPath))
        let read = button("Read Firmware", #selector(readFirmware), device: true)
        return column([
            row([outputPathField, choose], label: "Save as"),
            row([readSizeCombo, spacer(), button("Open Backup Folder", #selector(openBackupFolder)), read], label: "Read size")
        ])
    }

    private func writeView() -> NSView {
        configurePath(writeFileField, placeholder: "Select a raw .bin image")
        offsetField.stringValue = "0x0"
        offsetField.widthAnchor.constraint(equalToConstant: 102).isActive = true
        eraseAllCheckbox.toolTip = "Erases all sectors, including those outside the selected image."
        let choose = button("Choose...", #selector(chooseWriteFile))
        let verify = button("Verify Only", #selector(verifyFirmware), device: true)
        verify.toolTip = "Compare the file with flash at this offset without writing or erasing."
        let write = button("Write Firmware", #selector(writeFirmware), device: true)
        return column([
            row([writeFileField, choose], label: "Firmware"),
            row([offsetField, eraseAllCheckbox, spacer(), verify, write], label: "Offset")
        ])
    }

    private func logArea() -> NSView {
        progress.style = .bar
        progress.isIndeterminate = false
        progress.maxValue = 100
        progress.widthAnchor.constraint(equalToConstant: 170).isActive = true
        progressLabel.alignment = .right
        progressLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        progressLabel.widthAnchor.constraint(equalToConstant: 42).isActive = true
        cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelOperation))
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let status = row([progress, progressLabel, statusLabel, spacer(), cancelButton,
                          button("Copy Log", #selector(copyLog)), button("Clear Log", #selector(clearLog))])
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        logView.isEditable = false
        logView.isVerticallyResizable = true
        logView.autoresizingMask = [.width]
        logView.textContainer?.widthTracksTextView = true
        logView.textContainerInset = NSSize(width: 6, height: 6)
        scroll.documentView = logView
        return column([status, scroll])
    }

    private var port: String? {
        guard let selected = portPopup.titleOfSelectedItem, ports.contains(selected) else { return nil }
        return selected
    }

    @objc private func refreshPorts() {
        guard runner == nil, window.attachedSheet == nil else { return }
        let available = serialPorts()
        guard available != ports || portPopup.numberOfItems == 0 else { return }
        let previous = port
        ports = available
        portPopup.removeAllItems()
        let placeholder = ports.isEmpty ? "No serial ports found" : "Select a serial port"
        portPopup.addItem(withTitle: placeholder)
        portPopup.item(at: 0)?.isEnabled = false
        portPopup.addItems(withTitles: ports)
        if let selected = Flash.selectPort(ports, previous: previous) {
            portPopup.selectItem(withTitle: selected)
        } else {
            portPopup.selectItem(at: 0)
        }
        portChanged()
    }

    @objc private func portChanged() {
        if helperReady {
            statusLabel.stringValue = port == nil ? "Select a device" : "Ready"
        }
        updateControls()
    }

    private func updateControls() {
        controls.forEach { $0.isEnabled = runner == nil }
        deviceButtons.forEach { $0.isEnabled = runner == nil && helperReady && port != nil }
        cancelButton.isEnabled = runner != nil && task != .check && runner?.cancelled == false
    }

    private var connection: Connection? {
        guard let port, FileManager.default.fileExists(atPath: port) else {
            refreshPorts()
            showAlert(title: "Device disconnected", message: "Reconnect the board and confirm its serial port.")
            return nil
        }
        return Connection(port: port, chip: Flash.chipID(chipPopup.titleOfSelectedItem ?? Flash.chips[0]),
                          baud: baudPopup.titleOfSelectedItem ?? "460800",
                          before: beforeChoices[beforePopup.indexOfSelectedItem].value,
                          after: afterChoices[afterPopup.indexOfSelectedItem].value,
                          noStub: noStubCheckbox.state == .on, verbose: verboseCheckbox.state == .on)
    }

    @objc private func checkTool() {
        helperReady = false
        toolLabel.stringValue = "Checking esptool..."
        run(.check, connection: Connection(port: ""))
    }

    @objc private func probeFlash() {
        guard let connection else { return }
        run(.probe, connection: connection)
    }

    @objc private func chooseOutputPath() {
        let panel = NSSavePanel()
        panel.title = "Save Firmware Backup"
        panel.nameFieldStringValue = defaultBackupFileName()
        panel.directoryURL = backupDirectory()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url {
                self?.outputPathField.stringValue = url.path
            }
        }
    }

    @objc private func chooseWriteFile() {
        guard runner == nil, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Firmware Backup"
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        panel.directoryURL = backupDirectory()
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url {
                self?.writeFileField.stringValue = url.path
                self?.offsetField.stringValue = "0x0"
                self?.eraseAllCheckbox.state = .off
            }
        }
    }

    @objc private func readFirmware() {
        guard let connection else { return }
        let path = expandedPath(outputPathField.stringValue)
        guard path.hasPrefix("/") else {
            showAlert(title: "Choose a destination", message: "Select a folder and a new .bin file name.")
            return
        }
        do {
            let backup = try Backup(destination: URL(fileURLWithPath: path), size: readSizeCombo.stringValue)
            run(.read, connection: connection, operands: ["0", backup.size, backup.temporary.path], backup: backup)
        } catch {
            showAlert(title: "Cannot start backup", message: error.localizedDescription)
        }
    }

    @objc private func verifyFirmware() { useImage(.verify) }
    @objc private func writeFirmware() { useImage(.write) }

    private func useImage(_ operation: ToolTask) {
        guard var selected = connection else { return }
        let path = expandedPath(writeFileField.stringValue)
        guard path.hasPrefix("/"), URL(fileURLWithPath: path).pathExtension.lowercased() == "bin" else {
            showAlert(title: "Choose a firmware image", message: "Select a raw .bin file to continue.")
            return
        }
        do {
            let image = try FirmwareImage(URL(fileURLWithPath: path))
            let offset = try Flash.offset(offsetField.stringValue, count: image.count)
            if let backup = lastBackup, backup.image.url == image.url {
                guard backup.image.digest == image.digest else {
                    throw FlashError.invalid("The last backup has changed on disk. Check the file or make a new backup.")
                }
                if let chip = backup.chip {
                    let id = Flash.chipID(chip)
                    guard selected.chip == "auto" || selected.chip == id else {
                        throw FlashError.invalid("The last backup came from \(chip). Select a matching chip.")
                    }
                    selected.chip = id
                }
            }

            var operands = [offset, image.url.path]
            if operation == .write {
                let erase = eraseAllCheckbox.state == .on
                let warning = erase ? "ALL flash will be erased, including data outside this image." :
                    "All sectors touched by the image will be overwritten."
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = erase ? "Erase the entire chip and write firmware?" : "Overwrite firmware on this device?"
                alert.informativeText = """
                \(selected.port) (\(selected.chip))
                \(image.url.path)
                \(image.count) bytes at \(offset)

                \(warning) Check that the target board is compatible and its data is backed up.
                """
                alert.addButton(withTitle: "Cancel")
                let confirm = alert.addButton(withTitle: erase ? "Erase and Write" : "Write Firmware")
                confirm.hasDestructiveAction = true
                guard alert.runModal() == .alertSecondButtonReturn else { return }
                guard port == selected.port, FileManager.default.fileExists(atPath: selected.port) else {
                    throw FlashError.invalid("The selected device disconnected. Check the target and try again.")
                }
                guard try FirmwareImage(image.url).digest == image.digest else {
                    throw FlashError.invalid("The selected file changed during confirmation. Check the file and try again.")
                }
                if erase { operands.insert("--erase-all", at: 0) }
                eraseAllCheckbox.state = .off
            }
            appendLog("\nImage SHA-256 \(image.digest)\n")
            run(operation, connection: selected, operands: operands)
        } catch {
            showAlert(title: "Cannot use this firmware", message: error.localizedDescription)
        }
    }

    @objc private func cancelOperation() {
        guard let active = runner else { return }
        if task == .write && !confirmStop(quitting: false) { return }
        if runner === active { stop() }
    }

    private func confirmStop(quitting: Bool) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Stop the current operation?"
        alert.informativeText = task == .write ?
            "Interrupting a write may leave the board unable to boot until it is flashed again." :
            "Any incomplete backup will be discarded."
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: quitting ? "Stop and Quit" : "Stop Write").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func stop() {
        runner?.cancel()
        cancelButton.isEnabled = false
        statusLabel.stringValue = "Stopping..."
    }

    @objc private func clearLog() { logView.string = "" }

    @objc private func copyLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(logView.string, forType: .string)
        statusLabel.stringValue = "Log copied"
    }

    private func backupDirectory() -> URL {
        let path = expandedPath(outputPathField.stringValue)
        return path.hasPrefix("/") ? URL(fileURLWithPath: path).deletingLastPathComponent() :
            FileManager.default.homeDirectoryForCurrentUser
    }

    @objc private func openBackupFolder() {
        NSWorkspace.shared.open(backupDirectory())
    }

    private func nextBackup(in directory: URL) {
        var file = directory.appendingPathComponent(defaultBackupFileName())
        if file.path == lastBackup?.image.url.path || FileManager.default.fileExists(atPath: file.path) {
            file = directory.appendingPathComponent("esp32-flash-\(UUID().uuidString.prefix(8)).bin")
        }
        outputPathField.stringValue = file.path
    }

    private func run(_ operation: ToolTask, connection: Connection, operands: [String] = [], backup: Backup? = nil) {
        guard runner == nil else {
            backup?.discard()
            return
        }
        let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/esptool")
        let args = connection.arguments(operation, operands: operands)
        let active = ToolRunner()
        task = operation
        runner = active
        output = ToolOutput()
        updateControls()
        statusLabel.stringValue = operation.title
        progress.doubleValue = 0
        progressLabel.stringValue = ""
        progress.isIndeterminate = true
        progress.startAnimation(nil)
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                          reason: operation.title)
        if connection.verbose {
            appendLog("\n\(ISO8601DateFormatter().string(from: Date()))   \(ProcessInfo.processInfo.operatingSystemVersionString)\n")
        }
        appendLog("\n$ \(shellCommand(executable: "esptool", arguments: args))\n")
        do {
            try active.start(executable: executable, arguments: args, output: { [weak self] lines in
                self?.receive(lines)
            }) { [weak self] termination in
                self?.finish(operation, termination: termination, backup: backup)
            }
        } catch {
            backup?.discard()
            finishUI()
            helperReady = false
            toolLabel.stringValue = "esptool unavailable"
            statusLabel.stringValue = "Could not start esptool"
            appendLog("Cannot launch \(executable.path). \(error.localizedDescription)\n")
            updateControls()
            showAlert(title: "Cannot launch esptool", message: "Reinstall the complete app bundle or rebuild from source.\n\n\(error.localizedDescription)")
        }
    }

    private func receive(_ lines: [String]) {
        let previous = output.progress
        var text = ""
        for line in lines {
            let before = output.progress
            output.consume(line)
            if before != output.progress && verboseCheckbox.state != .on {
                if Int(before ?? -1) / 10 == Int(output.progress ?? 0) / 10 { continue }
            }
            text += line + "\n"
        }
        if !text.isEmpty { appendLog(text) }
        if let percent = output.progress, percent != previous {
            progress.stopAnimation(nil)
            progress.isIndeterminate = false
            // The tool can still fail verification or saving after the last transferred byte.
            progress.doubleValue = min(99, percent)
            progressLabel.stringValue = "\(Int(progress.doubleValue))%"
            if percent >= 100 { statusLabel.stringValue = task == .write ? "Checking write..." : "Saving backup..." }
        }
    }

    private func finishUI() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        runner = nil
        task = nil
        progress.stopAnimation(nil)
        progress.isIndeterminate = false
        updateControls()
    }

    private func finish(_ operation: ToolTask, termination: Termination, backup: Backup?) {
        let cancelled = runner?.cancelled == true
        finishUI()
        defer {
            backup?.discard()
            if quitAfterCancel { NSApp.terminate(nil) }
        }
        if cancelled {
            statusLabel.stringValue = "\(operation.title) cancelled"
            appendLog("\(statusLabel.stringValue).\n")
            return
        }
        if operation == .check {
            helperReady = termination.success
            toolLabel.stringValue = helperReady ? "esptool ready" : "esptool check failed"
            updateControls()
        }
        guard termination.success else {
            let message = "\(operation.title) failed (\(termination.description))"
            statusLabel.stringValue = message
            appendLog("\(message).\n")
            if !quitAfterCancel { showFailureGuidance(operation, termination: termination) }
            return
        }
        switch operation {
        case .read:
            guard let backup else { return }
            do {
                let image = try backup.finish(capacity: output.capacity)
                lastBackup = (image, output.chip)
                writeFileField.stringValue = image.url.path
                offsetField.stringValue = "0x0"
                eraseAllCheckbox.state = .off
                let directory = image.url.deletingLastPathComponent()
                UserDefaults.standard.set(directory, forKey: "backupDirectory")
                nextBackup(in: directory)
                appendLog("Saved \(image.count) bytes to \(image.url.path)\nSHA-256 \(image.digest)\n")
                statusLabel.stringValue = "Backup saved"
            } catch {
                statusLabel.stringValue = "Backup not saved"
                appendLog("Backup not saved. \(error.localizedDescription)\n")
                showAlert(title: "Backup not saved", message: error.localizedDescription)
                return
            }
        case .write:
            statusLabel.stringValue = output.verified ? "Write verified" : "Write finished, verification unconfirmed"
        case .verify:
            statusLabel.stringValue = "Flash matches image"
        case .probe:
            let size = output.capacity.map { " (\($0 / 1024) KB)" } ?? ""
            statusLabel.stringValue = (output.chip ?? "Probe finished") + size
        case .check:
            statusLabel.stringValue = port == nil ? "Select a device" : "Ready"
        }
        if operation == .write || operation == .read {
            progress.doubleValue = 100
            progressLabel.stringValue = "100%"
        }
        appendLog("\(statusLabel.stringValue).\n")
    }

    private func appendLog(_ text: String) {
        guard let storage = logView.textStorage else { return }
        let shouldScroll = logView.visibleRect.maxY >= logView.bounds.maxY - 4
        storage.append(NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.labelColor
        ]))
        if storage.length > 512_000 {
            storage.deleteCharacters(in: NSRange(location: 0, length: storage.length - 400_000))
        }
        if shouldScroll { logView.scrollToEndOfDocument(nil) }
    }

    private func serialPorts() -> [String] {
        let devPath = "/dev"
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: devPath) else {
            return []
        }

        return entries
            .filter { $0.hasPrefix("cu.") }
            .filter { isUsableSerialPortName($0) }
            .map { "\(devPath)/\($0)" }
            .sorted { lhs, rhs in
                let left = Flash.isUSB(lhs), right = Flash.isUSB(rhs)
                return left == right ? lhs.localizedStandardCompare(rhs) == .orderedAscending : left
            }
    }

    private func isUsableSerialPortName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let blockedFragments = [
            "bluetooth",
            "debug-console",
            "wlan-debug"
        ]
        return !blockedFragments.contains { lower.contains($0) }
    }

    private func defaultBackupFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "esp32-flash-\(formatter.string(from: Date())).bin"
    }

    private func expandedPath(_ path: String) -> String {
        (path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
    }

    private func shellCommand(executable: String, arguments: [String]) -> String {
        ([executable] + arguments).map(shellQuote).joined(separator: " ")
    }

    private func shellQuote(_ value: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.=/+,:")
        if value.rangeOfCharacter(from: safe.inverted) == nil {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    private func showFailureGuidance(_ operation: ToolTask, termination: Termination) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\(operation.title) failed (\(termination.description))"
        let error = output.lastError ?? ""
        let lower = error.lowercased()
        let hint: String
        if operation == .check {
            hint = "Reinstall the complete app bundle or rebuild from source. Check esptool runs without a connected device."
        } else if termination.reason == .uncaughtSignal {
            hint = "The system reported that esptool was stopped by a signal. Check the latest log entries before retrying."
        } else if lower.contains("could not open") || lower.contains("busy") {
            hint = "Confirm the serial port and close other serial monitors that might be using it."
        } else if lower.contains("failed to connect") || lower.contains("boot mode") || lower.contains("no serial data") {
            hint = "Try a USB data cable and 115200 baud. Hold BOOT, tap RESET, then release BOOT while connecting."
        } else if lower.contains("detecting flash size failed") {
            hint = "Use Probe Flash and enter the known flash capacity instead of ALL."
        } else if lower.contains("secure") || lower.contains("encryption") {
            hint = "Device protections may prevent this operation. Check the board's provisioning requirements."
        } else {
            hint = "Check the last lines of the log for details. Probe Flash can test the connection."
        }
        alert.informativeText = error.isEmpty ? hint : "\(error)\n\n\(hint)"
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Copy Log")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertSecondButtonReturn { self?.copyLog() }
        }
    }
}

private let app = NSApplication.shared
private let delegate = AppDelegate()
app.delegate = delegate
app.run()
