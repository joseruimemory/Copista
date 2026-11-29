import AppKit
import CopistaKit
import Foundation

/// The check behind `-watchCheck FOLDER`: FOLDER is the scans'
/// folder of a hidden copy of the app (`-libraryPath FOLDER`), with copies of scans made for it (`aberta`, `outra`,
/// `j-origem`, `j-destino`), pictures for the simulated scanner in `sim/` and a folder `fora/` that is not a scan. The
/// check does in the scans' folder what the Finder does (adds, renames, takes away, puts in the Trash), with a scan
/// open and with a picture being made, and writes one line per check to FOLDER/resultado.txt, then quits. What it
/// puts in the Trash it takes back to `fora/`. Hidden as `-moveCheck` (`AppModel.isCheck`): no Dock icon, its window
/// transparent and off every screen, no alert.
extension AppModel {
    func runWatchCheck(in folder: URL) async {
        Self.keepTheDisplayAwake()
        var lines: [String] = []
        let progress = folder.appendingPathComponent("progresso.txt")
        func flush() { try? (lines.joined(separator: "\n") + "\n").write(to: progress, atomically: true, encoding: .utf8) }
        func say(_ ok: Bool, _ text: String) { lines.append((ok ? "OK     " : "FALHA  ") + text); flush() }
        let fm = FileManager.default
        func settle(_ ns: UInt64 = 300_000_000) async { try? await Task.sleep(nanoseconds: ns) }
        func wait(_ tries: Int = 50, _ done: () -> Bool) async -> Bool {
            for _ in 0..<tries { if done() { return true }; await settle(100_000_000) }
            return done()
        }
        func quiet() async -> Bool { await wait(1200) { self.movesPending == 0 && self.pendingProcessing == 0 } }
        func listed(_ name: String) -> Bool { books.contains { $0.folder.lastPathComponent == name } }
        func ids(_ url: URL) -> [String] { (try? Book.manifestOnDisk(url))?.captures.map(\.id) ?? [] }
        func dates(_ url: URL) -> [Date] { (try? Book.manifestOnDisk(url))?.captures.map(\.date) ?? [] }
        func open(_ url: URL) -> Bool { book.map { CapturePlace.key($0.folder) == CapturePlace.key(url) } ?? false }
        /// Every file of every record is there, and no page or original is left out of a record.
        func whole(_ url: URL) -> Bool {
            guard let m = try? Book.manifestOnDisk(url) else { return false }
            let files = Set(m.captures.flatMap { [$0.original] + ($0.extras ?? []) + $0.pages.map(\.file) })
            let present = Set(["originals", "pages"].flatMap { sub in
                ((try? fm.contentsOfDirectory(atPath: url.appendingPathComponent(sub).path)) ?? [])
                    .filter { !$0.hasPrefix(".") }.map { "\(sub)/\($0)" } })
            return files.allSatisfy { fm.fileExists(atPath: url.appendingPathComponent($0).path) } && present.isSubset(of: files)
        }
        let outside = folder.appendingPathComponent("fora", isDirectory: true)
        /// From the Trash back to `fora/` (the check's copies never stay in the user's Trash).
        func back(_ trashed: URL?, as name: String) {
            guard let trashed else { return }
            try? fm.moveItem(at: trashed, to: outside.appendingPathComponent(name + "-do-lixo"))
        }
        reloadLibrary()
        let start = books.count

        // W1–W3. The list follows the Finder, by itself.
        var t0 = Date()
        try? fm.copyItem(at: folder.appendingPathComponent("outra"), to: folder.appendingPathComponent("nova"))
        var ok = await wait { listed("nova") }
        say(ok && books.count == start + 1, String(format: "W1 uma pasta nova no Finder: na lista em %.1f s (%d → %d)", Date().timeIntervalSince(t0), start, books.count))
        t0 = Date()
        try? fm.moveItem(at: folder.appendingPathComponent("nova"), to: folder.appendingPathComponent("nova-renomeada"))
        ok = await wait { listed("nova-renomeada") && !listed("nova") }
        say(ok, String(format: "W2 renomeada no Finder: a lista mostra o nome novo em %.1f s", Date().timeIntervalSince(t0)))
        t0 = Date()
        try? fm.moveItem(at: folder.appendingPathComponent("nova-renomeada"), to: outside.appendingPathComponent("nova-renomeada"))
        ok = await wait { !listed("nova-renomeada") }
        say(ok && books.count == start, String(format: "W3 tirada da pasta no Finder: saiu da lista em %.1f s", Date().timeIntervalSince(t0)))

        // W4. The open scan renamed in the Finder: closed, said, and listed under its new name.
        let a = folder.appendingPathComponent("aberta"), a2 = folder.appendingPathComponent("aberta-2")
        openBook(at: a)
        let opened = open(a)
        clearStatusRow()
        try? fm.moveItem(at: a, to: a2)
        ok = await wait { self.book == nil }
        let expected = String(localized: "The scan was moved or deleted outside Copista.")
        say(opened && ok && liveNotice == expected && listed("aberta-2") && !fm.fileExists(atPath: a.path),
            "W4 a aberta renomeada: fechada \(ok), linha de estado «\(liveNotice ?? "nada")», na lista como «aberta-2» \(listed("aberta-2"))")

        // W5 and W6. A picture being made when its scan goes: renamed (it goes to the scan under its new name), and
        // put in the Trash (it goes to a scan of its own). Nothing is made again at the old place.
        simulatorFolder = folder.appendingPathComponent("sim", isDirectory: true)
        choose(.simulator)
        let running = await wait(200) { self.isCameraRunning }
        say(running, "W5 o scanner simulado a dar imagem")
        if running {
            let a3 = folder.appendingPathComponent("aberta-3")
            for round in 1...2 {
                let here = round == 1 ? a2 : a3
                openBook(at: here)
                let before = ids(here)
                let title = book?.manifest.title ?? ""
                let gate = DispatchSemaphore(value: 0), reached = DispatchSemaphore(value: 0)
                checkBeforeStoring = { reached.signal(); gate.wait() }
                await takePicture()
                let held = await wait(100) { reached.wait(timeout: .now()) == .success }
                var trashed: URL?
                if round == 1 {
                    try? fm.moveItem(at: here, to: a3)
                } else {
                    var result: NSURL?
                    try? fm.trashItem(at: here, resultingItemURL: &result)
                    trashed = result as URL?
                }
                let closed = await wait { self.book == nil }
                checkBeforeStoring = nil
                gate.signal()
                _ = await quiet()
                await settle(800_000_000)
                if round == 1 {
                    let now = ids(a3)
                    say(held && closed && now.count == before.count + 1 && !fm.fileExists(atPath: here.path) && whole(a3),
                        "W5 fotografia a meio e a digitalização renomeada: foi para «aberta-3» (\(before.count) → \(now.count)), «aberta-2» não voltou a existir; «\(liveNotice ?? "nada")»")
                } else {
                    // The scan of saved pictures listed (with the disks busy, the list can come after the check looks).
                    _ = await wait(600) { self.books.contains { $0.title == String(localized: "\(title) — saved pictures") } }
                    let rescue = books.first { $0.title == String(localized: "\(title) — saved pictures") }
                    let kept = rescue.map { ids($0.folder) } ?? []
                    say(held && closed && kept.count == 1 && !fm.fileExists(atPath: here.path) && rescue.map { whole($0.folder) } == true,
                        "W6 fotografia a meio e a digitalização no Lixo: guardada em «\(rescue?.title ?? "nenhuma")» (\(kept.count)), «aberta-3» não voltou a existir; «\(liveNotice ?? "nada")»")
                    if let trashed, let m = try? Book.manifestOnDisk(trashed) {
                        say(m.captures.count == before.count, "W6 a digitalização no Lixo ficou como estava (\(m.captures.count) fotografias)")
                    }
                    back(trashed, as: "aberta-3")
                }
            }
            stopCamera()
        }

        // W7. «Move to Trash» from the menu (what the menu item calls), the scan open.
        let other = folder.appendingPathComponent("outra")
        openBook(at: other)
        let wasOpen = open(other)
        let trashUndo = UndoManager()
        trashUndo.groupsByEvent = false
        trashUndo.beginUndoGrouping()
        let trashedBefore = lastTrashed
        if let f = book?.folder { moveToTrashUndoably(f, undoManager: trashUndo) }
        // Until the Trash has answered (`lastTrashed`, then the undo registered): the folder leaves its place before
        // the Finder's answer comes, and with the disks busy that answer can take seconds (a ⌘Z sent before it undoes
        // nothing, and the check hangs).
        ok = await wait(600) { !fm.fileExists(atPath: other.path) && self.book == nil && self.lastTrashed != trashedBefore && trashUndo.canUndo }
        trashUndo.endUndoGrouping()
        say(wasOpen && ok && !listed("outra"), "W7 «Mover para o Lixo» no menu: fechada, no Lixo, fora da lista; «\(liveNotice ?? "nada")»; menu «\(trashUndo.undoMenuItemTitle)»")
        trashUndo.undo()
        ok = await wait { fm.fileExists(atPath: other.path) && open(other) && listed("outra") }
        say(ok, "W7 ⌘Z: «outra» saiu do Lixo para o sítio dela, aberta e na lista")
        // ⌘Z with the Settings in front: the menu's Undo, with the window in front having an undo manager of its own,
        // empty, as the Settings window has. It goes to the main window's.
        do {
            let settings = UndoManager()
            let main = windowUndoManager
            windowUndoManager = trashUndo
            trashUndo.beginUndoGrouping()
            moveToTrashUndoably(other, undoManager: trashUndo)
            let inTrash = await wait { !fm.fileExists(atPath: other.path) && trashUndo.canUndo }
            trashUndo.endUndoGrouping()
            refreshUndoMenu()
            // With a sheet or a panel in front, with nothing to undo of its own: nothing undone behind it.
            let sheet = UndoManager()
            let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
            let noneForASheet = undoTarget(key: sheet, fallsThrough: false) == nil && !fallsThrough(panel)
            performUndo(key: sheet, fallsThrough: false)
            await settle(500_000_000)
            let stillInTrash = !fm.fileExists(atPath: other.path)
            say(inTrash && noneForASheet && stillInTrash, "W7 ⌘Z com uma folha ou um painel à frente: nada desfeito por trás (\(noneForASheet)), «outra» ainda no Lixo \(stillInTrash)")
            let routed = undoTarget(key: settings, fallsThrough: true) === trashUndo
            performUndo(key: settings, fallsThrough: true)
            let back = await wait { fm.fileExists(atPath: other.path) && open(other) }
            let redoFollows = redoTarget(key: settings, fallsThrough: true) === trashUndo
            say(inTrash && routed && back && redoFollows, "W7 ⌘Z com as Definições à frente: o Desfazer do menu vai à janela principal (\(routed)), «outra» de volta \(back), o Refazer vai ao mesmo sítio \(redoFollows)")
            // Something typed in the Settings after it: ⇧⌘Z no longer puts the scan back in the Trash.
            settings.beginUndoGrouping()
            settings.registerUndo(withTarget: self) { _ in }
            settings.endUndoGrouping()
            await settle(300_000_000)
            let redoNowGoesNowhere = redoTarget(key: settings, fallsThrough: true) == nil
            performRedo(key: settings, fallsThrough: true)
            await settle(500_000_000)
            let stillHere = fm.fileExists(atPath: other.path)
            say(redoNowGoesNowhere && stillHere, "W7 escrito nas Definições depois do ⌘Z: o ⇧⌘Z já não volta a pôr «outra» no Lixo (\(redoNowGoesNowhere)), ainda no sítio \(stillHere)")
            windowUndoManager = main
        }
        // The redo registers its undo once the folder is in the Trash: in use, at the end of the event; here, inside a
        // group kept open until then (an undo manager without events refuses a registration outside a group).
        trashUndo.beginUndoGrouping()
        trashUndo.redo()
        // Until the scan is in the Trash again, where the Trash said (with the disks busy, it took seconds).
        ok = await wait(600) { !fm.fileExists(atPath: other.path) && self.lastTrashed.map { fm.fileExists(atPath: $0.path) } == true }
        await settle(500_000_000)
        trashUndo.endUndoGrouping()
        say(ok, "W7 ⇧⌘Z: de novo no Lixo")
        back(lastTrashed, as: "outra")

        // J. «Move Right» on a page on its way to another scan: refused, and the undos put
        // everything back where it was.
        let jFrom = folder.appendingPathComponent("j-origem"), jTo = folder.appendingPathComponent("j-destino")
        openBook(at: jFrom)
        let fromDates = dates(jFrom), toIDs = ids(jTo)
        let undo = UndoManager()
        undo.groupsByEvent = false
        let pages = ids(jFrom)
        if pages.count >= 3 {
            let moving = pages[1]
            remakeAllPages()
            undo.beginUndoGrouping(); transfer(moving, toBookAt: jTo, undoManager: undo); undo.endUndoGrouping()
            let leaving = isMovingOut(moving)
            clearStatusRow()
            undo.beginUndoGrouping(); nudge(moving, by: 1, undoManager: undo); undo.endUndoGrouping()
            let refused = liveNotice == String(localized: "This photograph is already on its way to another scan.")
            _ = await quiet()
            await settle()
            say(leaving && refused && ids(jTo).count == toIDs.count + 1,
                "J «Mover para a direita» numa página a caminho de outra: «\(liveNotice ?? "nada")»; passou para «j-destino» (\(toIDs.count) → \(ids(jTo).count))")
            var n = 0
            while undo.canUndo && n < 5 { undo.undo(); _ = await quiet(); await settle(); n += 1 }
            say(dates(jFrom) == fromDates && ids(jTo) == toIDs,
                "J depois de \(n) × ⌘Z: «j-origem» na ordem de antes \(dates(jFrom) == fromDates); «j-destino» como estava \(ids(jTo) == toIDs)")
        } else {
            say(false, "J «j-origem» não tem fotografias que cheguem: \(pages)")
        }

        // W8. The scans' folder on a disk that is ejected and plugged back (a disk image of the check's own, mounted
        // hidden from the Finder): the list follows the Finder again after it comes back.
        func hdiutil(_ args: [String]) -> Bool {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }
        // The image beside the check's folder; the place it is mounted on the Mac's own disk (an empty folder): macOS
        // refuses to mount an image on a folder of an external disk («Permission denied»).
        let image = folder.appendingPathComponent("disco.dmg")
        let mount = FileManager.default.temporaryDirectory
            .appendingPathComponent("CopistaVigia-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        let disk = mount.appendingPathComponent("digitalizacoes", isDirectory: true)
        if hdiutil(["create", "-size", "20m", "-fs", "APFS", "-volname", "CopistaVigia", "-quiet", image.path]),
           hdiutil(["attach", "-nobrowse", "-mountpoint", mount.path, "-quiet", image.path]) {
            try? fm.createDirectory(at: disk, withIntermediateDirectories: true)
            libraryURL = disk
            await settle(500_000_000)
            try? fm.copyItem(at: jTo, to: disk.appendingPathComponent("no-disco"))
            let before = await wait { listed("no-disco") }
            // With a scan of the disk open: closed, said as a disk disconnected, and open again when it is back.
            openBook(at: disk.appendingPathComponent("no-disco"))
            let openedOnDisk = open(disk.appendingPathComponent("no-disco"))
            // Spotlight may hold a disk just mounted for a moment: detached by force, as a disk pulled out would be.
            let ejected = hdiutil(["detach", "-force", "-quiet", mount.path])
            let unmounted = await wait(100) { !fm.fileExists(atPath: disk.path) }
            var gone = false
            if unmounted { gone = await wait { self.books.isEmpty } }
            let closedForDisk = await wait { self.book == nil }
            let diskNotice = liveNotice
            say(openedOnDisk && closedForDisk && diskNotice == String(localized: "The scan's disk was disconnected. The scan opens again when the disk is back."),
                "W8 a aberta no disco ejectado: fechada \(closedForDisk), «\(diskNotice ?? "nada")»")
            if !gone { lines.append("NOTA   W8 sem o disco: \(self.books.map(\.title)); a pasta existe \(fm.fileExists(atPath: disk.path))") }
            let back = hdiutil(["attach", "-nobrowse", "-mountpoint", mount.path, "-quiet", image.path])
            let relisted = await wait { listed("no-disco") }
            let reopened = await wait { open(disk.appendingPathComponent("no-disco")) }
            say(reopened, "W8 o disco de volta: «no-disco» aberta outra vez; «\(liveNotice ?? "nada")»")
            try? fm.copyItem(at: jTo, to: disk.appendingPathComponent("depois-de-voltar"))
            let follows = await wait { listed("depois-de-voltar") }
            say(before && ejected && gone && back && relisted && follows,
                "W8 o disco ejectado e ligado de novo: na lista antes \(before), vazia sem o disco \(gone), de volta \(relisted), e a seguir o Finder outra vez \(follows)")
            libraryURL = folder
            _ = hdiutil(["detach", "-force", "-quiet", mount.path])
        } else {
            say(false, "W8 não foi possível fazer o disco de ensaio")
        }
        // The empty folder it was mounted on goes (only when empty: a disk still mounted there is left alone).
        if (try? fm.contentsOfDirectory(atPath: mount.path))?.isEmpty == true { try? fm.removeItem(at: mount) }

        let text = lines.joined(separator: "\n") + "\n"
        try? text.write(to: folder.appendingPathComponent("resultado.txt"), atomically: true, encoding: .utf8)
        Self.log.info("watch check:\n\(text, privacy: .public)")
        NSApp.terminate(nil)
    }
}
