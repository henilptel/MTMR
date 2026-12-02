//
//  TouchBar.swift
//  MTMR
//
//  Created by Anton Palgunov on 18/03/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import Cocoa

struct ExactItem {
    let identifier: NSTouchBarItem.Identifier
    let presetItem: BarItemDefinition
}

let appSupportDirectory = NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true).first!.appending("/MTMR")
let standardConfigPath = appSupportDirectory.appending("/items.json")

extension ItemType {
    var identifierBase: String {
        switch self {
        case .staticButton(title: _):
            return "com.toxblh.mtmr.staticButton."
        case .appleScriptTitledButton(source: _):
            return "com.toxblh.mtmr.appleScriptButton."
        case .shellScriptTitledButton(source: _):
            return "com.toxblh.mtmr.shellScriptButton."
        case .timeButton(formatTemplate: _, timeZone: _, locale: _):
            return "com.toxblh.mtmr.timeButton."
        case .battery:
            return "com.toxblh.mtmr.battery."
        case .cpu(refreshInterval: _):
            return "com.toxblh.mtmr.cpu."
        case .dock(autoResize: _, filter: _):
            return "com.toxblh.mtmr.dock"
        case .volume:
            return "com.toxblh.mtmr.volume"
        case .brightness(refreshInterval: _):
            return "com.toxblh.mtmr.brightness"
        case .weather(interval: _, units: _, api_key: _, icon_type: _):
            return "com.toxblh.mtmr.weather"
        case .yandexWeather(interval: _):
            return "com.toxblh.mtmr.yandexWeather"
        case .currency(interval: _, from: _, to: _, full: _):
            return "com.toxblh.mtmr.currency"
        case .inputsource:
            return "com.toxblh.mtmr.inputsource."
        case .music(interval: _):
            return "com.toxblh.mtmr.music."
        case .group(items: _):
            return "com.toxblh.mtmr.groupBar."
        case .dynamicBookmarks(source: _, openInApp: _):
            return "com.toxblh.mtmr.dynamicBookmarks."
        case .clipboardPreview(hideAfter: _, maxChars: _):
            return "com.toxblh.mtmr.clipboardPreview."
        case .nightShift:
            return "com.toxblh.mtmr.nightShift."
        case .dnd:
            return "com.toxblh.mtmr.dnd."
        case .pomodoro(interval: _):
            return PomodoroBarItem.identifier
        case .network(flip: _):
            return NetworkBarItem.identifier
        case .darkMode:
            return DarkModeBarItem.identifier
        case .swipe(direction: _, fingers: _, minOffset: _, sourceApple: _, sourceBash: _):
            return "com.toxblh.mtmr.swipe."
        case .upnext(from: _, to: _, maxToShow: _, autoResize: _):
            return "com.connorgmeehan.mtmrup.next."
        case .sprite:
            return "com.toxblh.mtmr.sprite."
        }
    }
}

extension NSTouchBarItem.Identifier {
    static let controlStripItem = NSTouchBarItem.Identifier("com.toxblh.mtmr.controlStrip")
}

class TouchBarController: NSObject, NSTouchBarDelegate {
    static let shared = TouchBarController()

    var touchBar: NSTouchBar!
    var actionGroup: GroupBarItem?   // a group opened by an openGroup action

    fileprivate var lastPresetPath = ""
    var jsonItems: [BarItemDefinition] = []
    var itemDefinitions: [NSTouchBarItem.Identifier: BarItemDefinition] = [:]
    var items: [NSTouchBarItem.Identifier: NSTouchBarItem] = [:]
    var leftIdentifiers: [NSTouchBarItem.Identifier] = []
    var centerIdentifiers: [NSTouchBarItem.Identifier] = []
    var rightIdentifiers: [NSTouchBarItem.Identifier] = []
    var basicViewIdentifier = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollView.".appending(UUID().uuidString))
    var basicView: BasicView?
    var swipeItems: [SwipeItem] = []

    var blacklistAppIdentifiers: [String] = []
    var frontmostApplicationIdentifier: String? {
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    // Backs the `matchDirectory` general parameter; kept in sync by a
    // file-watcher on `.terminal_cwd`, written by a shell hook.
    var currentTerminalDirectory: String = ""
    private var terminalDirectorySource: DispatchSourceFileSystemObject?

    func setupTerminalDirectoryWatcher() {
        let path = appSupportDirectory.appending("/.terminal_cwd")
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }

        currentTerminalDirectory = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""

        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: DispatchQueue(label: "TerminalDirectoryChanged"))
        source.setEventHandler(handler: { [weak self] in
            let newValue = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            DispatchQueue.main.async {
                guard let self = self, newValue != self.currentTerminalDirectory else { return }
                self.currentTerminalDirectory = newValue
                self.prepareTouchBar()
            }
        })
        source.setCancelHandler(handler: { close(fd) })
        source.resume()
        terminalDirectorySource = source
    }

    private override init() {
        super.init()
        SupportedTypesHolder.sharedInstance.register(
            typename: "exitTouchbar",
            item: .staticButton(title: "exit"),
            actions: [
                Action(trigger: .singleTap, value: .custom(closure: { [weak self] in self?.dismissTouchBar() }))
            ],
            legacyAction: .none,
            legacyLongAction: .none
        )

        SupportedTypesHolder.sharedInstance.register(typename: "close") { _ in
            (
                item: .staticButton(title: ""),
                actions: [
                    Action(trigger: .singleTap, value: .custom(closure: { [weak self] in
                        self?.closeGroup()
                    }))
                ],
                legacyAction: .none,
                legacyLongAction: .none,
                parameters: [.width: .width(30), .image: .image(source: (NSImage(named: NSImage.stopProgressFreestandingTemplateName))!)])
        }

        blacklistAppIdentifiers = AppSettings.blacklistedAppIds
        setupTerminalDirectoryWatcher()

        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeApplicationChanged), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeApplicationChanged), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeApplicationChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        reloadStandardConfig()
    }

    func createAndUpdatePreset(newJsonItems: [BarItemDefinition]) {
        if let oldBar = self.touchBar {
            minimizeSystemModal(oldBar)
        }
        touchBar = NSTouchBar()
        jsonItems = newJsonItems
        itemDefinitions = [:]

        loadItemDefinitions(jsonItems: jsonItems)
        
        updateActiveApp()
    }
    
    func didItemsChange(prevItems: [NSTouchBarItem.Identifier: NSTouchBarItem], prevSwipeItems: [SwipeItem]) -> Bool {
        var changed = items.count != prevItems.count || swipeItems.count != prevSwipeItems.count
        
        if !changed {
            for (item, prevItem) in zip(items, prevItems) {
                if item.key != prevItem.key {
                    changed = true
                    break
                }
            }
        }

        if !changed {
            for (swipeItem, prevSwipeItem) in zip(swipeItems, prevSwipeItems) {
                if !swipeItem.isEqual(prevSwipeItem) {
                    changed = true
                    break
                }
            }
        }

        return changed
    }
    
    func prepareTouchBar() {
        let prevItems = items
        let prevSwipeItems = swipeItems

        createItems()

        let changed = didItemsChange(prevItems: prevItems, prevSwipeItems: prevSwipeItems)

        if !changed {
            return
        }
        
        let centerItems = centerIdentifiers.compactMap({ (identifier) -> NSTouchBarItem? in
            items[identifier]
        })

        let centerScrollArea = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollArea.".appending(UUID().uuidString))
        let scrollArea = ScrollViewItem(identifier: centerScrollArea, items: centerItems)
        
        basicViewIdentifier = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollView.".appending(UUID().uuidString))

        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = [basicViewIdentifier]

        let leftItems = leftIdentifiers.compactMap({ (identifier) -> NSTouchBarItem? in
            items[identifier]
        })
        let rightItems = rightIdentifiers.compactMap({ (identifier) -> NSTouchBarItem? in
            items[identifier]
        })

        basicView = BasicView(identifier: basicViewIdentifier, leftItems: leftItems, centerItem: scrollArea, rightItems: rightItems, swipeItems: swipeItems)
        basicView?.legacyGesturesEnabled = AppSettings.multitouchGestures
    }

    @objc func activeApplicationChanged(_: Notification) {
        updateActiveApp()
    }

    func updateActiveApp() {
        if frontmostApplicationIdentifier != nil && blacklistAppIdentifiers.firstIndex(of: frontmostApplicationIdentifier!) != nil {
            dismissTouchBar()
        } else {
            prepareTouchBar()
            if touchBarContainsAnyItems() {
                presentTouchBar()
            } else {
                dismissTouchBar()
            }
        }
    }
    
    func touchBarContainsAnyItems() -> Bool {
        return items.count != 0 || swipeItems.count != 0
    }

    func reloadStandardConfig() {
        let presetPath = standardConfigPath
        if !FileManager.default.fileExists(atPath: presetPath),
            let defaultPreset = Bundle.main.path(forResource: "defaultPreset", ofType: "json") {
            try? FileManager.default.createDirectory(atPath: appSupportDirectory, withIntermediateDirectories: true, attributes: nil)
            try? FileManager.default.copyItem(atPath: defaultPreset, toPath: presetPath)
        }

        reloadPreset(path: presetPath)
    }

    func reloadPreset(path: String) {
        lastPresetPath = path
        let items = path.fileData?.barItemDefinitions() ?? [BarItemDefinition(type: .staticButton(title: "bad preset"), actions: [], action: .none, legacyLongAction: .none, additionalParameters: [:])]
        createAndUpdatePreset(newJsonItems: items)
    }

    func loadItemDefinitions(jsonItems: [BarItemDefinition]) {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "HH-mm-ss"
        let time = dateFormatter.string(from: Date())
        for item in jsonItems {
            let identifierString = item.type.identifierBase.appending(time + "--" + UUID().uuidString)
            let identifier = NSTouchBarItem.Identifier(identifierString)
            itemDefinitions[identifier] = item

            // Configure the clipboard poller from every definition load (not
            // just when the chip is actually shown) — it must already be
            // running before we can even decide whether to show the chip.
            if case let .clipboardPreview(hideAfter: hideAfter, maxChars: maxChars) = item.type {
                ClipboardMonitor.shared.configure(hideAfter: hideAfter, maxChars: maxChars)
            }

            if item.align == .left {
                leftIdentifiers.append(identifier)
            }
            if item.align == .right {
                rightIdentifiers.append(identifier)
            }
            if item.align == .center {
                centerIdentifiers.append(identifier)
            }
        }
    }

    func createItems() {
        let previousItems = items
        let previousSwipeItems = swipeItems
        items = [:]
        swipeItems = []

        for (identifier, definition) in itemDefinitions {
            var show = true

            if let frontApp = frontmostApplicationIdentifier {
                if case let .matchAppId(regexString)? = definition.additionalParameters[.matchAppId] {
                    let regex = try! NSRegularExpression(pattern: regexString)
                    let range = NSRange(location: 0, length: frontApp.count)
                    if regex.firstMatch(in: frontApp, range: range) == nil {
                        show = false
                    }
                }
            }

            if case let .matchDirectory(regexString)? = definition.additionalParameters[.matchDirectory] {
                let regex = try! NSRegularExpression(pattern: regexString)
                let range = NSRange(location: 0, length: currentTerminalDirectory.count)
                if currentTerminalDirectory.isEmpty || regex.firstMatch(in: currentTerminalDirectory, range: range) == nil {
                    show = false
                }
            }

            // Only occupy Touch Bar space while there's actually something to
            // paste — see ClipboardMonitor, which keeps polling regardless of
            // this chip's on-screen presence so it can flip this back on.
            if case .clipboardPreview = definition.type, ClipboardMonitor.shared.previewText == nil {
                show = false
            }

            if show {
                // Reuse the existing instance when this item was already visible,
                // instead of recreating (and re-triggering shell/AppleScript buttons)
                // on every single app-switch event.
                if let existingItem = previousItems[identifier] {
                    items[identifier] = existingItem
                } else if let existingSwipeItem = previousSwipeItems.first(where: { $0.identifier == identifier }) {
                    swipeItems.append(existingSwipeItem)
                } else {
                    let item = createItem(forIdentifier: identifier, definition: definition)
                    if item is SwipeItem {
                        swipeItems.append(item as! SwipeItem)
                    } else {
                        items[identifier] = item
                    }
                }
            }
        }
    }

    @objc func setupControlStripPresence() {
        DFRSystemModalShowsCloseBoxWhenFrontMost(false)
        let item = NSCustomTouchBarItem(identifier: .controlStripItem)
        item.view = NSButton(image: #imageLiteral(resourceName: "StatusImage"), target: self, action: #selector(presentTouchBar))
        NSTouchBarItem.addSystemTrayItem(item)
        updateControlStripPresence()
    }

    func updateControlStripPresence() {
        let showMtmrButtonOnControlStrip = touchBarContainsAnyItems()
        DFRElementSetControlStripPresenceForIdentifier(.controlStripItem, showMtmrButtonOnControlStrip)
    }

    @objc private func presentTouchBar() {
        if AppSettings.showControlStripState {
            presentSystemModal(touchBar, systemTrayItemIdentifier: .controlStripItem)
        } else {
            presentSystemModal(touchBar, placement: 1, systemTrayItemIdentifier: .controlStripItem)
        }
        updateControlStripPresence()
    }

    @objc private func dismissTouchBar() {
        if touchBarContainsAnyItems() {
            minimizeSystemModal(touchBar)
        }
        updateControlStripPresence()
    }

    @objc func resetControlStrip() {
        dismissTouchBar()
        updateActiveApp()
    }

    func touchBar(_: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        if identifier == basicViewIdentifier {
            return basicView
        }

        return nil
    }

    func createItem(forIdentifier identifier: NSTouchBarItem.Identifier, definition item: BarItemDefinition) -> NSTouchBarItem? {
        var barItem: NSTouchBarItem!
        switch item.type {
        case let .staticButton(title: title):
            barItem = CustomButtonTouchBarItem(identifier: identifier, title: title)
        case let .appleScriptTitledButton(source: source, refreshInterval: interval, alternativeImages: alternativeImages):
            barItem = AppleScriptTouchBarItem(identifier: identifier, source: source, interval: interval, alternativeImages: alternativeImages)
        case let .shellScriptTitledButton(source: source, refreshInterval: interval):
            barItem = ShellScriptTouchBarItem(identifier: identifier, source: source, interval: interval)
        case let .timeButton(formatTemplate: template, timeZone: timeZone, locale: locale):
            barItem = TimeTouchBarItem(identifier: identifier, formatTemplate: template, timeZone: timeZone, locale: locale)
        case .battery:
            barItem = BatteryBarItem(identifier: identifier)
        case let .cpu(refreshInterval: refreshInterval):
            barItem = CPUBarItem(identifier: identifier, refreshInterval: refreshInterval)
        case let .dock(autoResize: autoResize, filter: regexString):
            if let regexString = regexString {
                guard let regex = try? NSRegularExpression(pattern: regexString, options: []) else {
                    barItem = CustomButtonTouchBarItem(identifier: identifier, title: "Bad regex")
                    break
                }
                barItem = AppScrubberTouchBarItem(identifier: identifier, autoResize: autoResize, filter: regex)
            } else {
                barItem = AppScrubberTouchBarItem(identifier: identifier, autoResize: autoResize)
            }
        case .volume:
            if case let .image(source)? = item.additionalParameters[.image] {
                barItem = VolumeViewController(identifier: identifier, image: source.image)
            } else {
                barItem = VolumeViewController(identifier: identifier)
            }
        case let .brightness(refreshInterval: interval):
            if case let .image(source)? = item.additionalParameters[.image] {
                barItem = BrightnessViewController(identifier: identifier, refreshInterval: interval, image: source.image)
            } else {
                barItem = BrightnessViewController(identifier: identifier, refreshInterval: interval)
            }
        case let .weather(interval: interval, units: units, api_key: api_key, icon_type: icon_type):
            barItem = WeatherBarItem(identifier: identifier, interval: interval, units: units, api_key: api_key, icon_type: icon_type)
        case let .yandexWeather(interval: interval):
            barItem = YandexWeatherBarItem(identifier: identifier, interval: interval)
        case let .currency(interval: interval, from: from, to: to, full: full):
            barItem = CurrencyBarItem(identifier: identifier, interval: interval, from: from, to: to, full: full)
        case .inputsource:
            barItem = InputSourceBarItem(identifier: identifier)
        case let .music(interval: interval, disableMarquee: disableMarquee):
            barItem = MusicBarItem(identifier: identifier, interval: interval, disableMarquee: disableMarquee)
        case let .group(items: items):
            barItem = GroupBarItem(identifier: identifier, items: items)
        case let .dynamicBookmarks(source: source, openInApp: openInApp):
            barItem = BookmarksBarItem(identifier: identifier, source: source, openInApp: openInApp)
        case .clipboardPreview:
            // hideAfter/maxChars already handed to ClipboardMonitor in
            // loadItemDefinitions() — this only ever gets created while a
            // preview is already active (see the show gate in createItems()).
            // width (if any) is passed straight through and applied as a
            // max, not the generic fixed-width behavior below — see the
            // guard on that block and ClipboardPreviewBarItem's own comment.
            var clipboardMaxWidth: CGFloat?
            if case let .width(value)? = item.additionalParameters[.width] {
                clipboardMaxWidth = value
            }
            barItem = ClipboardPreviewBarItem(identifier: identifier, maxWidth: clipboardMaxWidth)
        case .nightShift:
            barItem = NightShiftBarItem(identifier: identifier)
        case .dnd:
            barItem = DnDBarItem(identifier: identifier)
        case let .pomodoro(workTime: workTime, restTime: restTime):
            barItem = PomodoroBarItem(identifier: identifier, workTime: workTime, restTime: restTime)
        case let .network(flip: flip, units: units):
            barItem = NetworkBarItem(identifier: identifier, flip: flip, units: units)
        case .darkMode:
            barItem = DarkModeBarItem(identifier: identifier)
        case let .swipe(direction: direction, fingers: fingers, minOffset: minOffset, sourceApple: sourceApple, sourceBash: sourceBash):
            barItem = SwipeItem(identifier: identifier, direction: direction, fingers: fingers, minOffset: minOffset, sourceApple: sourceApple, sourceBash: sourceBash)
        case let .upnext(from: from, to: to, maxToShow: maxToShow, autoResize: autoResize):
            barItem = UpNextScrubberTouchBarItem(identifier: identifier, interval: 60, from: from, to: to, maxToShow: maxToShow, autoResize: autoResize)
        case let .sprite(folder: folder, idle: idle, start: start, crop: crop, size: size):
            barItem = SpriteBarItem(identifier: identifier, folder: folder, idle: idle, start: start, crop: crop, size: size)
        }

        if let action = self.action(forItem: item), let item = barItem as? CustomButtonTouchBarItem {
            item.actions.append(ItemAction(trigger: .singleTap, action))
        }
        if let longAction = self.longAction(forItem: item), let item = barItem as? CustomButtonTouchBarItem {
            item.actions.append(ItemAction(trigger: .longTap, longAction))
        }
        
        if let touchBarItem = barItem as? CustomButtonTouchBarItem {
            for action in item.actions {
                if case let .cycleScriptOutput(sources: sources) = action.value {
                    touchBarItem.actions.append(ItemAction(trigger: action.trigger, self.cycleScriptOutputClosure(for: touchBarItem, sources: sources)))
                } else if case let .showScriptOutput(executable: executable, parameters: parameters, duration: duration, closeGroup: closeGroup) = action.value {
                    touchBarItem.actions.append(ItemAction(trigger: action.trigger, self.showScriptOutputClosure(for: touchBarItem, executable: executable, parameters: parameters, duration: duration, closeGroup: closeGroup)))
                } else if case let .openGroup(items: groupItems) = action.value {
                    touchBarItem.actions.append(ItemAction(trigger: action.trigger, { [weak self] in
                        let group = GroupBarItem(identifier: NSTouchBarItem.Identifier("com.toxblh.mtmr.actionGroup." + UUID().uuidString), items: groupItems)
                        self?.actionGroup = group   // keep it alive while it is shown
                        group.showPopover(nil)
                    }))
                } else {
                    touchBarItem.actions.append(ItemAction(trigger: action.trigger, self.closure(for: action)))
                }
            }
        }
        if case let .bordered(bordered)? = item.additionalParameters[.bordered], let item = barItem as? CustomButtonTouchBarItem {
            item.isBordered = bordered
        }
        if case let .background(color)? = item.additionalParameters[.background], let item = barItem as? CustomButtonTouchBarItem {
            item.backgroundColor = color
        }
        // ClipboardPreviewBarItem applies its own max-width constraint above
        // instead (content-hugging, shrinks to fit short previews) — the
        // generic fixed equalToConstant behavior here would defeat that.
        if case let .width(value)? = item.additionalParameters[.width], let widthBarItem = barItem as? CanSetWidth, !(barItem is ClipboardPreviewBarItem) {
            widthBarItem.setWidth(value: value)
        }
        if case let .imageActualSize(actual)? = item.additionalParameters[.imageActualSize], let item = barItem as? CustomButtonTouchBarItem {
            item.imageActualSize = actual
        }
        if case let .image(source)? = item.additionalParameters[.image], let item = barItem as? CustomButtonTouchBarItem {
            item.image = item.imageActualSize ? source.rawImage : source.image
        }
        if case let .title(value)? = item.additionalParameters[.title] {
            if let item = barItem as? GroupBarItem {
                item.collapsedRepresentationLabel = value
            } else if let item = barItem as? BookmarksBarItem {
                item.collapsedRepresentationLabel = value
            } else if let item = barItem as? CustomButtonTouchBarItem {
                item.title = value
            }
        }
        return barItem
    }
    
    func closure(for action: Action) -> (() -> Void)? {
        switch action.value {
        case let .hidKey(keycode: keycode):
            return { HIDPostAuxKey(keycode) }
        case let .keyPress(keycode: keycode, flags: flags):
            return { GenericKeyPress(keyCode: CGKeyCode(keycode), flags: flags).send() }
        case let .appleScript(source: source):
            guard let appleScript = source.appleScript else {
                print("cannot create apple script for item \(action)")
                return {}
            }
            return {
                DispatchQueue.appleScriptQueue.async {
                    var error: NSDictionary?
                    appleScript.executeAndReturnError(&error)
                    if let error = error {
                        print("error \(error) when handling \(action) ")
                    }
                }
            }
        case let .shellScript(executable: executable, parameters: parameters):
            return {
                let task = Process()
                task.launchPath = executable
                task.arguments = parameters
                task.launch()
            }
        case let .openUrl(url: url):
            return {
                if let url = URL(string: url), NSWorkspace.shared.open(url) {
                    #if DEBUG
                        print("URL was successfully opened")
                    #endif
                } else {
                    print("error", url)
                }
            }
        case let .custom(closure: closure):
            return closure
        case let .sprite(name: name):
            return { SpriteBarItem.play(name) }
        case .none:
            return nil
        case .cycleScriptOutput:
            // Handled specially in createItem() (needs a reference to the
            // specific CustomButtonTouchBarItem to advance/read its own
            // cycle state) — should never actually reach here, but the
            // switch must stay exhaustive.
            print("cycleScriptOutput action reached the generic closure(for:) path unexpectedly for \(action)")
            return nil
        case .showScriptOutput, .openGroup:
            // Handled specially in createItem(), like cycleScriptOutput.
            print("showScriptOutput action reached the generic closure(for:) path unexpectedly for \(action)")
            return nil
        }
    }

    // Closes an open group and shows the main bar again.
    // Just restore the main view's identifier instead of a full reloadPreset() (minimize + rebuild everything +
    // re-present): that caused a visible flash to the default Touch Bar and recreated every item. The delegate must
    // be restored too: showPopover() makes the GroupBarItem the delegate, and leaving it there blanks the bar.
    func closeGroup() {
        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = [basicViewIdentifier]
        actionGroup = nil
    }

    func showScriptOutputClosure(for item: CustomButtonTouchBarItem, executable: String, parameters: [String], duration: Double, closeGroup: Bool = false) -> () -> Void {
        var running = false   // read and written on the main queue only
        return { [weak item] in
            guard let item = item, !running else { return }
            running = true
            // While the program runs, each stdout line it prints shows as a live step behind a spinner.
            // The spinner timer exists only during the run; nothing ticks in the background otherwise.
            let frames = Array("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏")
            var frame = 0
            var step = ""
            item.reveal(String(frames[0]), for: 0)
            let spinner = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak item] _ in
                frame += 1
                item?.reveal("\(frames[frame % frames.count]) \(step)", for: 0)
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak item] in
                let task = Process()
                task.executableURL = URL(fileURLWithPath: executable)
                task.arguments = parameters
                let pipe = Pipe()
                task.standardOutput = pipe
                task.standardError = FileHandle.nullDevice
                task.standardInput = FileHandle.nullDevice
                var text = ""
                do {
                    try task.run()
                    let handle = pipe.fileHandleForReading
                    var buffer = Data()
                    func take(_ lineData: Data) {
                        let line = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespaces)
                        guard !line.isEmpty else { return }
                        if line.hasPrefix("sprite:") {   // a line for the sprite item, not for the button
                            let name = String(line.dropFirst(7))
                            DispatchQueue.main.async { SpriteBarItem.play(name) }
                            return
                        }
                        text = line
                        DispatchQueue.main.async { step = line }
                    }
                    while true {   // read until the program closes stdout; lines show as they arrive
                        let chunk = handle.availableData
                        if chunk.isEmpty { break }
                        buffer.append(chunk)
                        while let nl = buffer.firstIndex(of: 10) {
                            take(buffer.subdata(in: buffer.startIndex..<nl))
                            buffer.removeSubrange(buffer.startIndex...nl)
                        }
                    }
                    if !buffer.isEmpty { take(buffer) }
                    task.waitUntilExit()
                    if text.isEmpty { text = task.terminationStatus == 0 ? "✓" : "✗ exit \(task.terminationStatus)" }
                } catch {
                    text = "✗ \(error.localizedDescription)"
                }
                DispatchQueue.main.async { [weak item, weak self] in
                    spinner.invalidate()
                    running = false
                    SpriteBarItem.endLoop()
                    item?.reveal(text, for: duration)
                    if closeGroup {
                        DispatchQueue.main.asyncAfter(deadline: .now() + max(duration, 1)) { self?.closeGroup() }
                    }
                }
            }
        }
    }

    func cycleScriptOutputClosure(for item: CustomButtonTouchBarItem, sources: [SourceProtocol]) -> () -> Void {
        return { [weak item] in
            guard let item = item else { return }
            let newIndex = item.cycleAdvance(stateCount: sources.count)
            // Index 0 is fully handled synchronously inside cycleAdvance
            // (restore snapshot / resume auto-refresh) — nothing to fetch.
            guard newIndex > 0, newIndex - 1 < sources.count else { return }
            guard let command = sources[newIndex - 1].string else { return }

            DispatchQueue.shellScriptQueue.async { [weak item] in
                let output = ShellScriptTouchBarItem.runCapturingOutput(command, timeout: 10.0)
                let text = output.isEmpty ? "?" : output
                // Same ANSI color/underline support the widget's own primary
                // output already gets — a cycle state's script can style
                // itself (e.g. an underline to visually distinguish a
                // different metric) the same way, no separate mechanism.
                let attributed = ShellScriptTouchBarItem.attributedString(fromANSIEscaped: text)
                DispatchQueue.main.async { [weak item] in
                    // The user may have tapped again (or cycled all the way
                    // back to 0) while this script was still running —
                    // applying a stale fetch now would silently show text
                    // for a different state than the one currently active.
                    guard let item = item, item.cycleIndex == newIndex else { return }
                    item.attributedTitle = attributed
                }
            }
        }
    }

    func action(forItem item: BarItemDefinition) -> (() -> Void)? {
        switch item.legacyAction {
        case let .hidKey(keycode: keycode):
            return { HIDPostAuxKey(keycode) }
        case let .keyPress(keycode: keycode, flags: flags):
            return { GenericKeyPress(keyCode: CGKeyCode(keycode), flags: flags).send() }
        case let .appleScript(source: source):
            guard let appleScript = source.appleScript else {
                print("cannot create apple script for item \(item)")
                return {}
            }
            return {
                DispatchQueue.appleScriptQueue.async {
                    var error: NSDictionary?
                    appleScript.executeAndReturnError(&error)
                    if let error = error {
                        print("error \(error) when handling \(item) ")
                    }
                }
            }
        case let .shellScript(executable: executable, parameters: parameters):
            return {
                let task = Process()
                task.launchPath = executable
                task.arguments = parameters
                task.launch()
            }
        case let .openUrl(url: url):
            return {
                if let url = URL(string: url), NSWorkspace.shared.open(url) {
                    #if DEBUG
                        print("URL was successfully opened")
                    #endif
                } else {
                    print("error", url)
                }
            }
        case let .custom(closure: closure):
            return closure
        case .none:
            return nil
        }
    }

    func longAction(forItem item: BarItemDefinition) -> (() -> Void)? {
        switch item.legacyLongAction {
        case let .hidKey(keycode: keycode):
            return { HIDPostAuxKey(keycode) }
        case let .keyPress(keycode: keycode, flags: flags):
            return { GenericKeyPress(keyCode: CGKeyCode(keycode), flags: flags).send() }
        case let .appleScript(source: source):
            guard let appleScript = source.appleScript else {
                print("cannot create apple script for item \(item)")
                return {}
            }
            return {
                var error: NSDictionary?
                appleScript.executeAndReturnError(&error)
                if let error = error {
                    print("error \(error) when handling \(item) ")
                }
            }
        case let .shellScript(executable: executable, parameters: parameters):
            return {
                let task = Process()
                task.launchPath = executable
                task.arguments = parameters
                task.launch()
            }
        case let .openUrl(url: url):
            return {
                if let url = URL(string: url), NSWorkspace.shared.open(url) {
                    #if DEBUG
                        print("URL was successfully opened")
                    #endif
                } else {
                    print("error", url)
                }
            }
        case let .custom(closure: closure):
            return closure
        case .none:
            return nil
        }
    }
}

protocol CanSetWidth {
    func setWidth(value: CGFloat)
}

extension NSCustomTouchBarItem: CanSetWidth {
    func setWidth(value: CGFloat) {
        view.widthAnchor.constraint(equalToConstant: value).isActive = true
    }
}

extension NSPopoverTouchBarItem: CanSetWidth {
    func setWidth(value: CGFloat) {
        view?.widthAnchor.constraint(equalToConstant: value).isActive = true
    }
}

extension BarItemDefinition {
    var align: Align {
        if case let .align(result)? = additionalParameters[.align] {
            return result
        }
        return .center
    }
}
