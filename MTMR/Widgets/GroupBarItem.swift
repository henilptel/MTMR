//
//  GroupBarItem.swift
//  MTMR
//
//  Created by Daniel Apatin on 11.05.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
import Cocoa

class GroupBarItem: NSPopoverTouchBarItem, NSTouchBarDelegate {
    var jsonItems: [BarItemDefinition]
    var closeButtonWidth: CGFloat

    var itemDefinitions: [NSTouchBarItem.Identifier: BarItemDefinition] = [:]
    var items: [NSTouchBarItem.Identifier: NSTouchBarItem] = [:]
    var leftIdentifiers: [NSTouchBarItem.Identifier] = []
    var centerIdentifiers: [NSTouchBarItem.Identifier] = []
    var centerItems: [NSTouchBarItem] = []
    var rightIdentifiers: [NSTouchBarItem.Identifier] = []
    var scrollArea: NSCustomTouchBarItem?
    var centerScrollArea = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollArea.".appending(UUID().uuidString))

    init(identifier: NSTouchBarItem.Identifier, items: [BarItemDefinition], closeButtonWidth: CGFloat = 30) {
        jsonItems = items
        self.closeButtonWidth = closeButtonWidth
        super.init(identifier: identifier)
        popoverTouchBar.delegate = self
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {}

    @objc override func showPopover(_: Any?) {
        itemDefinitions = [:]
        items = [:]
        leftIdentifiers = []
        centerItems = []
        rightIdentifiers = []

        loadItemDefinitions(jsonItems: jsonItems)
        createItems()

        centerItems = centerIdentifiers.compactMap({ (identifier) -> NSTouchBarItem? in
            items[identifier]
        })

        centerScrollArea = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollArea.".appending(UUID().uuidString))
        scrollArea = ScrollViewItem(identifier: centerScrollArea, items: centerItems)

        // Mirrors BookmarksBarItem's close button — without an explicit way
        // back, a group has no exit at all once expanded (unlike a plain
        // NSPopoverTouchBarItem, this class bypasses AppKit's own popover
        // dismissal by driving TouchBarController.shared.touchBar directly).
        let closeIdentifier = NSTouchBarItem.Identifier("com.toxblh.mtmr.group.close.".appending(UUID().uuidString))
        let closeButton = CustomButtonTouchBarItem(identifier: closeIdentifier, title: "")
        closeButton.image = NSImage(named: NSImage.stopProgressFreestandingTemplateName)
        closeButton.actions.append(ItemAction(trigger: .singleTap, {
            TouchBarController.shared.touchBar.delegate = TouchBarController.shared
            TouchBarController.shared.touchBar.defaultItemIdentifiers = [TouchBarController.shared.basicViewIdentifier]
        }))
        closeButton.setWidth(value: closeButtonWidth)
        items[closeIdentifier] = closeButton
        rightIdentifiers.append(closeIdentifier)

        TouchBarController.shared.touchBar.delegate = self
        TouchBarController.shared.touchBar.defaultItemIdentifiers = []
        TouchBarController.shared.touchBar.defaultItemIdentifiers = leftIdentifiers + [centerScrollArea] + rightIdentifiers

        if AppSettings.showControlStripState {
            presentSystemModal(TouchBarController.shared.touchBar, systemTrayItemIdentifier: .controlStripItem)
        } else {
            presentSystemModal(TouchBarController.shared.touchBar, placement: 1, systemTrayItemIdentifier: .controlStripItem)
        }
    }

    func touchBar(_: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        if identifier == centerScrollArea {
            return scrollArea
        }
        if identifier.rawValue.hasPrefix("com.toxblh.mtmr.group.close.") {
            return items[identifier]
        }

        guard let item = self.items[identifier],
            let definition = self.itemDefinitions[identifier],
            definition.align != .center else {
            return nil
        }
        return item
    }

    func loadItemDefinitions(jsonItems: [BarItemDefinition]) {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "HH-mm-ss"
        let time = dateFormatter.string(from: Date())
        for item in jsonItems {
            let identifierString = item.type.identifierBase.appending(time + "--" + UUID().uuidString)
            let identifier = NSTouchBarItem.Identifier(identifierString)
            itemDefinitions[identifier] = item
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
        for (identifier, definition) in itemDefinitions {
            items[identifier] = TouchBarController.shared.createItem(forIdentifier: identifier, definition: definition)
        }
    }
}
