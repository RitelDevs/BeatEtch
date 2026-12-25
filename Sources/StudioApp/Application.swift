import AppKit
import Combine
import StudioCore
import SwiftUI

@main
@MainActor
enum BeatEtchApplication {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let studio = Studio()
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1190, height: 784),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
    private var updates: AnyCancellable?
    private var keys: Any?
    private var openedFile = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let view = NSHostingView(rootView: StudioView(studio: studio))
        window.contentView = view
        window.title = StudioBrand.displayName
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(srgbRed: 0.094, green: 0.105, blue: 0.125, alpha: 1)
        window.contentMinSize = NSSize(width: 900, height: 620)
        window.isReleasedWhenClosed = false; window.delegate = self
        window.center(); window.setFrameAutosaveName("StudioEditor")
        installMenus()
        updates = studio.$dirty.sink { [weak self] in self?.window.isDocumentEdited = $0 }
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            let lane = PerformanceKeys.codes.firstIndex(of: event.keyCode)
            if event.type == .keyUp {
                guard let lane, let point = self.studio.activeTouches[-lane - 1] else { return event }
                self.studio.touchEnded(-lane - 1, point, event.timestamp)
                return nil
            }
            guard !(self.window.firstResponder is NSTextView),
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            else { return event }
            if let lane {
                if !event.isARepeat {
                    let point = CGPoint(x: (Double(lane) + 0.5) / 8, y: 0.08)
                    self.studio.touchBegan(-lane - 1, point, event.timestamp)
                }
                return nil
            }
            switch event.keyCode {
            case 49: if !event.isARepeat { self.studio.togglePlayback() }; return nil
            case 15: if !event.isARepeat { self.studio.toggleRecording() }; return nil
            case 8: if !event.isARepeat { self.studio.toggleLoop() }; return nil
            case 53 where self.studio.isDrafting: self.studio.discardPhrase(); return nil
            case 51, 117: self.studio.deleteSelected(); return nil
            default: return event
            }
        }
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        Task { if !openedFile { await studio.openDemo() } }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { openedFile = true; studio.openURL(url); window.makeKeyAndOrderFront(nil) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { window.makeKeyAndOrderFront(nil) }
        return true
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil); return false
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        studio.stop(); return studio.permitDiscard() ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) { studio.closeSession() }
    func windowDidResignKey(_ notification: Notification) {
        if studio.isRecording { studio.stop() }
        else { studio.cancelTouches() }
    }
    @objc private func newDoc() { studio.newProject() }
    @objc private func openDoc() { studio.openProject() }
    @objc private func openDemo() { Task { await studio.openDemo() } }
    @objc private func saveDoc() { studio.saveProject() }
    @objc private func importSong() { studio.importAudio() }
    @objc private func exportChart() { studio.exportPEZ() }
    @objc private func play() { studio.togglePlayback() }
    @objc private func record() { studio.toggleRecording() }
    @objc private func loop() { studio.toggleLoop() }
    @objc private func undoEdit() {
        if let view = window.firstResponder as? NSTextView, let undo = view.undoManager { undo.undo() }
        else { studio.undo() }
    }
    @objc private func redoEdit() {
        if let view = window.firstResponder as? NSTextView, let undo = view.undoManager { undo.redo() }
        else { studio.redo() }
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undoEdit): return (window.firstResponder as? NSTextView)?.undoManager?.canUndo ?? studio.canUndo
        case #selector(redoEdit): return (window.firstResponder as? NSTextView)?.undoManager?.canRedo ?? studio.canRedo
        case #selector(exportChart): return studio.hasAudio && !studio.project.notes.isEmpty && studio.canEdit
        case #selector(openDemo): return studio.canEdit && !studio.isPreparingDemo
        case #selector(loop): return studio.hasAudio && studio.canEdit
        case #selector(newDoc), #selector(openDoc), #selector(saveDoc), #selector(importSong): return !studio.isDrafting
        case #selector(record): return studio.hasAudio && !studio.isDrafting
        case #selector(play): return studio.hasAudio
        default: return true
        }
    }
    private func installMenus() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(); main.addItem(item); let menu = NSMenu(title: title)
            item.submenu = menu; return menu
        }
        func action(_ menu: NSMenu, _ title: String, _ selector: Selector, _ key: String = "",
                    shift: Bool = false, target: AnyObject? = nil) {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: key)
            item.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
            item.target = target
        }
        let app = submenu(StudioBrand.name)
        action(app, "关于 \(StudioBrand.displayName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp)
        app.addItem(.separator())
        action(app, "隐藏 \(StudioBrand.name)", #selector(NSApplication.hide(_:)), "h", target: NSApp)
        action(app, "退出 \(StudioBrand.name)", #selector(NSApplication.terminate(_:)), "q", target: NSApp)
        let file = submenu("文件")
        action(file, "新建工程", #selector(newDoc), "n", target: self)
        action(file, "打开工程…", #selector(openDoc), "o", target: self)
        action(file, "打开示例《夜航》", #selector(openDemo), target: self)
        action(file, "保存工程", #selector(saveDoc), "s", target: self)
        file.addItem(.separator())
        action(file, "导入音乐…", #selector(importSong), "i", target: self)
        action(file, "导出 PEZ…", #selector(exportChart), "e", target: self)
        action(file, "关闭窗口", #selector(NSWindow.performClose(_:)), "w")
        let edit = submenu("编辑")
        action(edit, "撤销", #selector(undoEdit), "z", target: self)
        action(edit, "重做", #selector(redoEdit), "z", shift: true, target: self)
        edit.addItem(.separator())
        action(edit, "剪切", #selector(NSText.cut(_:)), "x")
        action(edit, "拷贝", #selector(NSText.copy(_:)), "c")
        action(edit, "粘贴", #selector(NSText.paste(_:)), "v")
        action(edit, "全选", #selector(NSText.selectAll(_:)), "a")
        let transport = submenu("播放")
        action(transport, "播放 / 暂停", #selector(play), target: self)
        action(transport, "开始 / 停止录制", #selector(record), target: self)
        action(transport, "切换选区循环", #selector(loop), target: self)
        NSApp.mainMenu = main
    }
}
