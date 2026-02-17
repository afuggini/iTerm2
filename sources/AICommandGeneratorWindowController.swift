//
//  AICommandGeneratorWindowController.swift
//  iTerm2SharedARC
//
//  Created by Claude on 2/17/26.
//

import Cocoa

private class AICommandGeneratorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        (windowController as? AICommandGeneratorWindowController)?.dismiss()
    }
}

@objc(AICommandGeneratorWindowController)
class AICommandGeneratorWindowController: NSWindowController, NSTextFieldDelegate, AITermControllerDelegate {

    private let textField: NSTextField
    private let spinner: NSProgressIndicator
    private let containerView: NSVisualEffectView
    private let iconView: NSImageView

    private var aiController: AITermController?
    private var isGenerating = false
    private var clickMonitor: Any?

    @objc var onCommandGenerated: ((String) -> Void)?
    @objc var onDismiss: (() -> Void)?

    var shellName: String = "zsh"
    var workingDirectory: String = "~"

    override init(window: NSWindow?) {
        let panelWidth: CGFloat = 600
        let panelHeight: CGFloat = 48

        let panel = AICommandGeneratorPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true

        containerView = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight))
        containerView.blendingMode = .behindWindow
        containerView.material = .hudWindow
        containerView.state = .active
        containerView.wantsLayer = true
        containerView.layer?.cornerRadius = 10
        containerView.layer?.masksToBounds = true

        textField = NSTextField()
        textField.placeholderString = "Describe the command you need\u{2026}"
        textField.font = NSFont.systemFont(ofSize: 15)
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.cell?.wraps = false
        textField.cell?.isScrollable = true
        textField.textColor = .labelColor

        spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.sizeToFit()
        spinner.isHidden = true

        iconView = NSImageView()
        if let aiImage = NSImage.it_imageNamed("aiterm", for: AICommandGeneratorWindowController.self) {
            aiImage.isTemplate = true
            iconView.image = aiImage
        }
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.contentTintColor = .secondaryLabelColor

        super.init(window: panel)

        panel.contentView = containerView
        containerView.addSubview(iconView)
        containerView.addSubview(textField)
        containerView.addSubview(spinner)

        let margin: CGFloat = 14
        let iconSize: CGFloat = 20

        iconView.translatesAutoresizingMaskIntoConstraints = false
        textField.translatesAutoresizingMaskIntoConstraints = false
        spinner.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: margin),
            iconView.centerYAnchor.constraint(equalTo: containerView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: iconSize),
            iconView.heightAnchor.constraint(equalToConstant: iconSize),

            textField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            textField.trailingAnchor.constraint(equalTo: spinner.leadingAnchor, constant: -10),
            textField.centerYAnchor.constraint(equalTo: containerView.centerYAnchor),

            spinner.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -margin),
            spinner.centerYAnchor.constraint(equalTo: containerView.centerYAnchor),
        ])

        textField.delegate = self
    }

    @objc convenience init(shellName: String, workingDirectory: String) {
        self.init(window: nil)
        self.shellName = shellName
        self.workingDirectory = workingDirectory
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) not supported")
    }

    @objc func present(relativeTo parentWindow: NSWindow) {
        guard let panel = window else { return }

        let parentFrame = parentWindow.frame
        let panelFrame = panel.frame
        let x = parentFrame.origin.x + (parentFrame.width - panelFrame.width) / 2
        let y = parentFrame.origin.y + parentFrame.height * 0.65

        panel.setFrameOrigin(NSPoint(x: x, y: y))
        parentWindow.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textField)

        textField.stringValue = ""
        textField.isEditable = true
        textField.placeholderString = "Describe the command you need\u{2026}"
        isGenerating = false
        spinner.isHidden = true
        spinner.stopAnimation(nil)

        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] event in
            guard let self, let panel = self.window else { return event }
            let locationInPanel = event.locationInWindow
            if event.window != panel {
                self.dismiss()
            } else if !panel.contentView!.frame.contains(locationInPanel) {
                self.dismiss()
            }
            return event
        }
    }

    @objc func dismiss() {
        guard let panel = window, panel.isVisible else { return }
        aiController?.cancel()
        aiController = nil
        isGenerating = false

        if let monitor = clickMonitor {
            NSEvent.removeMonitor(monitor)
            clickMonitor = nil
        }

        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)

        // Defer the callback to avoid releasing self while still executing.
        let callback = onDismiss
        onDismiss = nil
        DispatchQueue.main.async {
            callback?()
        }
    }

    private func startGenerating(query: String) {
        isGenerating = true
        spinner.isHidden = false
        spinner.startAnimation(nil)
        textField.isEditable = false
        textField.stringValue = ""
        textField.placeholderString = "Generating command\u{2026}"

        let registration = AITermControllerRegistrationHelper.instance.registration
        let controller = AITermController(registration: registration)
        controller.delegate = self
        aiController = controller

        let prompt = buildPrompt(userQuery: query)
        controller.request(query: prompt)
    }

    private func buildPrompt(userQuery: String) -> String {
        return """
        You are a terminal command generator for macOS. Given a natural language description, \
        output ONLY the terminal command. No explanations, no markdown formatting, no code blocks, \
        no backticks, no trailing newline. Just the raw command text.

        Shell: \(shellName)
        Working directory: \(workingDirectory)

        Request: \(userQuery)
        """
    }

    // MARK: - NSTextFieldDelegate

    func control(_ control: NSControl,
                 textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(insertNewline(_:)) {
            let query = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty && !isGenerating {
                startGenerating(query: query)
            }
            return true
        }
        if commandSelector == #selector(cancelOperation(_:)) {
            dismiss()
            return true
        }
        return false
    }

    // MARK: - AITermControllerDelegate

    func aitermControllerWillSendRequest(_ sender: AITermController) {
    }

    func aitermController(_ sender: AITermController, offerChoice choice: String) {
        DispatchQueue.main.async { [weak self] in
            let command = choice.trimmingCharacters(in: .whitespacesAndNewlines)
            self?.onCommandGenerated?(command)
            self?.dismiss()
        }
    }

    func aitermController(_ sender: AITermController, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.spinner.stopAnimation(nil)
            self.spinner.isHidden = true
            self.isGenerating = false
            self.textField.isEditable = true
            self.textField.placeholderString = "Describe the command you need\u{2026}"

            let parentWindow = self.window?.parent
            self.dismiss()

            if let parentWindow {
                let alert = NSAlert()
                alert.messageText = "AI Error"
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "OK")
                alert.beginSheetModal(for: parentWindow)
            }
        }
    }

    func aitermControllerRequestRegistration(
        _ sender: AITermController,
        completion: @escaping (AITermController.Registration) -> ()
    ) {
        guard let parentWindow = window?.parent else {
            dismiss()
            return
        }
        AITermControllerRegistrationHelper.instance.requestRegistration(in: parentWindow) { [weak self] registration in
            if let registration {
                completion(registration)
            } else {
                self?.dismiss()
            }
        }
    }

    func aitermController(_ sender: AITermController, didStreamUpdate update: String?) {}
    func aitermController(_ sender: AITermController, didStreamAttachment: LLM.Message.Attachment) {}
    func aitermController(_ sender: AITermController, didCreateVectorStore id: String, withName name: String) {}
    func aitermController(_ sender: AITermController, didFailToCreateVectorStoreWithError: Error) {}
    func aitermController(_ sender: AITermController, didUploadFileWithID id: String) {}
    func aitermController(_ sender: AITermController, didFailToUploadFileWithError: Error) {}
    func aitermControllerDidAddFilesToVectorStore(_ sender: AITermController) {}
    func aitermControllerDidFailToAddFilesToVectorStore(_ sender: AITermController, error: Error) {}
    func aitermController(_ sender: AITermController, willInvokeFunction function: LLM.AnyFunction) {}
    func aitermControllerDidCancelOutstandingRequest(_ sender: AITermController) {}
}
