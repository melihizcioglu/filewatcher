import Cocoa

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var watcher: FileSystemWatcher?
    
    // Security‑scoped bookmark saklamak için anahtar
    private let watchedFolderBookmarkDefaultsKey = "WatchedFolderBookmark"
    private var watchedFolderURL: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menü çubuğu ikonu
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.title = "📁"
            button.action = #selector(openMenu(_:))
            button.target = self
        }

        // Bildirim izni iste
        NotificationManager.shared.requestAuthorization()

        // Önceden seçilmiş klasörü geri yüklemeyi dene, yoksa seçim paneli aç
        restoreWatchedFolderOrAskUser()
    }

    @objc func openMenu(_ sender: Any?) {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Select Folder to Watch…", action: #selector(selectFolder), keyEquivalent: "S"))
        menu.addItem(NSMenuItem(title: "Open Watched Folder", action: #selector(openFolder), keyEquivalent: "O"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    @objc func openFolder() {
        if let url = watchedFolderURL {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func quit() {
        NSApplication.shared.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        watcher?.stopMonitoring()
    }

    // MARK: - Folder selection & watcher management

    private func restoreWatchedFolderOrAskUser() {
        let defaults = UserDefaults.standard
        if let bookmarkData = defaults.data(forKey: watchedFolderBookmarkDefaultsKey) {
            var isStale = false
            do {
                let url = try URL(resolvingBookmarkData: bookmarkData,
                                   options: [.withSecurityScope],
                                   relativeTo: nil,
                                   bookmarkDataIsStale: &isStale)
                if isStale {
                    // Eski ise yeniden seçtirelim
                    print("Bookmark stale; asking user to reselect folder…")
                    askUserToSelectFolder()
                    return
                }
                guard url.startAccessingSecurityScopedResource() else {
                    print("Security‑scoped resource erişimi başlatılamadı")
                    askUserToSelectFolder()
                    return
                }
                watchedFolderURL = url
                startWatching(url: url)
            } catch {
                print("Bookmark çözme hatası: \(error)")
                askUserToSelectFolder()
            }
        } else {
            askUserToSelectFolder()
        }
    }

    @objc private func selectFolder() {
        askUserToSelectFolder()
    }

    private func askUserToSelectFolder() {
        let panel = NSOpenPanel()
        panel.title = "Select a folder to watch"
        panel.message = "Uygulama bu klasördeki değişiklikleri izleyecek ve bildirim gönderecek."
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.saveBookmarkAndStart(url: url)
        }
    }

    private func saveBookmarkAndStart(url: URL) {
        do {
            let bookmarkData = try url.bookmarkData(options: [.withSecurityScope],
                                                    includingResourceValuesForKeys: nil,
                                                    relativeTo: nil)
            UserDefaults.standard.set(bookmarkData, forKey: watchedFolderBookmarkDefaultsKey)
            guard url.startAccessingSecurityScopedResource() else {
                print("Security‑scoped resource erişimi başlatılamadı (seçim sonrası)")
                return
            }
            watchedFolderURL = url
            startWatching(url: url)
            NotificationManager.shared.sendNotification(title: "İzleme başlatıldı", body: url.path)
        } catch {
            print("Bookmark oluşturma hatası: \(error)")
        }
    }

    private func startWatching(url: URL) {
        watcher?.stopMonitoring()
        watcher = FileSystemWatcher(path: url.path) { path, flags in
            print("Event: \(path) flags: \(flags)")
            if let message = self.describeEvent(path: path, flags: flags) {
                NotificationManager.shared.sendNotification(title: message.title, body: message.body)
            }
        }
        watcher?.startMonitoring()
        print("Watching: \(url.path)")
    }

    private func describeEvent(path: String, flags: FSEventStreamEventFlags) -> (title: String, body: String)? {
        let isDirectory = (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir)) != 0
        let isFile = (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsFile)) != 0
        let entity = isDirectory ? "Klasör" : (isFile ? "Dosya" : "Öğe")
        let fileExists = FileManager.default.fileExists(atPath: path)

        if (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated)) != 0 {
            return ("\(entity) oluşturuldu", path)
        }
        if (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved)) != 0 {
            return ("\(entity) silindi", path)
        }
        if (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed)) != 0 {
            // İzlenen klasörden dışarı taşımak (Çöp Kutusu dahil) genelde "renamed" olarak gelir
            // ve eski yol artık mevcut değildir. Bunu silinmiş gibi raporlayalım.
            if !fileExists {
                return ("\(entity) silindi", path)
            }
            return ("\(entity) yeniden adlandırıldı", path)
        }
        if (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified)) != 0 {
            return ("\(entity) değiştirildi", path);
        }
        if (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemXattrMod)) != 0 {
            return ("\(entity) öznitelikleri değişti", path)
        }
        if (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemChangeOwner)) != 0 {
            return ("\(entity) sahipliği değişti", path)
        }
        if (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemFinderInfoMod)) != 0 {
            return ("\(entity) Finder bilgisi değişti", path)
        }
        // Varlık artık yoksa (örn. çöp kutusuna taşındı veya silindi) silinmiş kabul et
        if !fileExists {
            return ("\(entity) silindi", path)
        }
        // Diğer durumlar için genel mesaj
        return ("\(entity) değişti", path)
    }
}
