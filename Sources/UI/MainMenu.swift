import AppKit

/// The menu bar, on screen while the app is regular (Settings, About or a prompt open): the app menu, whose About,
/// Settings… and Quit are the status menu's own, and the Edit menu, whose key equivalents are how ⌘Z, ⌘X, ⌘C, ⌘V and ⌘A
/// reach the field in focus, a password pasted into Settings among them.
@MainActor
enum MainMenu {
    static func make() -> NSMenu {
        let bar = NSMenu()
        bar.addItem(holding: appMenu())
        bar.addItem(holding: editMenu())
        return bar
    }

    private static func appMenu() -> NSMenu {
        let statusMenu = StatusItemManager.shared
        let menu = NSMenu()
        menu.addItem(item(L10n.string("menu.about"), #selector(StatusItemManager.openAbout), target: statusMenu))
        menu.addItem(.separator())
        menu.addItem(item(L10n.string("menu.settings"), #selector(StatusItemManager.openSettings), ",", target: statusMenu))
        menu.addItem(.separator())
        menu.addItem(item(L10n.string("main_menu.hide"), #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(.separator())
        menu.addItem(item(L10n.string("menu.quit"), #selector(StatusItemManager.quit), "q", target: statusMenu))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.string("main_menu.edit"))
        // The window's undo manager answers these; no class Swift sees declares them.
        menu.addItem(item(L10n.string("main_menu.undo"), Selector(("undo:")), "z"))
        menu.addItem(item(L10n.string("main_menu.redo"), Selector(("redo:")), "Z"))
        menu.addItem(.separator())
        menu.addItem(item(L10n.string("main_menu.cut"), #selector(NSText.cut(_:)), "x"))
        menu.addItem(item(L10n.string("main_menu.copy"), #selector(NSText.copy(_:)), "c"))
        menu.addItem(item(L10n.string("main_menu.paste"), #selector(NSText.paste(_:)), "v"))
        menu.addItem(item(L10n.string("main_menu.select_all"), #selector(NSText.selectAll(_:)), "a"))
        return menu
    }

    /// An item sent to the target, or, with none, to the first responder that answers it. An upper-case key adds Shift.
    private static func item(
        _ title: String, _ action: Selector, _ key: String = "", target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }
}

private extension NSMenu {
    /// The submenu as an item of this menu, under its title.
    func addItem(holding submenu: NSMenu) {
        let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}
