// SPDX-License-Identifier: Apache-2.0

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct PortholeWidgetBundle: WidgetBundle {
    var body: some Widget {
        MacsWidget()
        SessionActivityWidget()
        if #available(iOS 18, *) { OpenMacControl() }
    }
}

// MARK: - Widget

struct MacsConfig: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Mac"
    static let description = IntentDescription("Choose a Mac, or leave it empty for the one used last.")
    @Parameter(title: "Mac") var mac: MacEntity?
}

struct MacsEntry: TimelineEntry {
    let date: Date
    let macs: [ListedMac]
    var first: ListedMac? { macs.first }
}

struct MacsProvider: AppIntentTimelineProvider {
    private func entry(_ c: MacsConfig) -> MacsEntry {
        var macs = MacList.recent
        if let id = c.mac?.id, let i = macs.firstIndex(where: { $0.id == id }) { macs.insert(macs.remove(at: i), at: 0) }
        return MacsEntry(date: Date(), macs: macs)
    }
    func placeholder(in context: Context) -> MacsEntry {
        MacsEntry(date: Date(), macs: [ListedMac(id: "1", name: "Studio", terminal: true, symbol: "macstudio"), ListedMac(id: "2", name: "MacBook", terminal: true, symbol: "macbook")])
    }
    func snapshot(for c: MacsConfig, in context: Context) async -> MacsEntry {
        let e = entry(c)
        return context.isPreview && e.macs.isEmpty ? placeholder(in: context) : e
    }
    func timeline(for c: MacsConfig, in context: Context) async -> Timeline<MacsEntry> { Timeline(entries: [entry(c)], policy: .never) }
}

struct MacsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "macs", intent: MacsConfig.self, provider: MacsProvider()) { MacsWidgetView(entry: $0) }
            .configurationDisplayName("Your Macs")
            .description("Open a Mac's screen or terminal.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct MacsWidgetView: View {
    let entry: MacsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .systemMedium: medium
            case .accessoryCircular:
                ZStack { AccessoryWidgetBackground(); Image(systemName: entry.first?.icon ?? "desktopcomputer").font(.title2) }
                    .accessibilityLabel(label)
            case .accessoryRectangular:
                HStack(spacing: 8) {
                    Image(systemName: entry.first?.icon ?? "desktopcomputer").font(.title3)
                    VStack(alignment: .leading) {
                        Text(entry.first?.name ?? "Porthole").font(.headline).lineLimit(1)
                        Text("Open screen").font(.caption)
                    }
                    Spacer(minLength: 0)
                }
            case .accessoryInline: Label(entry.first?.name ?? "Porthole", systemImage: entry.first?.icon ?? "desktopcomputer")
            default: small
            }
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
        .widgetURL(entry.first.map { OpenLink(mac: $0.id, terminal: false).url })
    }

    private var label: Text { entry.first.map { Text("Open \($0.name)") } ?? Text("Open Porthole") }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: entry.first?.icon ?? "desktopcomputer").font(.title2).foregroundStyle(Color("AccentColor")).widgetAccentable()
            Spacer(minLength: 0)
            if let m = entry.first {
                Text(m.name).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                Text("Tap to open").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Open Porthole").font(.headline)
                Text("Add a Mac to see it here").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var medium: some View {
        if entry.macs.isEmpty { small } else {
            VStack(spacing: 8) {
                ForEach(entry.macs.prefix(3)) { m in
                    HStack(spacing: 10) {
                        Link(destination: OpenLink(mac: m.id, terminal: false).url) {
                            Label { Text(m.name).font(.subheadline.weight(.semibold)).lineLimit(1) } icon: {
                                Image(systemName: m.icon).foregroundStyle(Color("AccentColor")).widgetAccentable()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if m.terminal {
                            Link(destination: OpenLink(mac: m.id, terminal: true).url) {
                                Image(systemName: "terminal").frame(width: 40, height: 30)
                                    .background(Color("AccentColor").opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .accessibilityLabel(Text("Open terminal on \(m.name)"))
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
    }
}

// MARK: - Control Center, Lock Screen and Action button

@available(iOS 18, *)
struct OpenMacControlConfig: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Open Mac"
    @Parameter(title: "Mac") var mac: MacEntity?
}

@available(iOS 18, *)
struct OpenMacControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "openmac", intent: OpenMacControlConfig.self) { config in
            let mac = config.mac.flatMap { c in MacList.read().first { $0.id == c.id } } ?? MacList.recent.first
            ControlWidgetButton(action: OpenFromControl(mac)) {
                Label { mac.map { Text($0.name) } ?? Text("Porthole") } icon: { Image(systemName: mac?.icon ?? "desktopcomputer") }
            }
        }
        .displayName("Open Mac")
        .description("Opens a Mac's screen in Porthole.")
    }
}

// MARK: - Live Activity

struct SessionActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionAttributes.self) { context in
            HStack(spacing: 12) {
                icon(context).font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    name(context).font(.headline).lineLimit(1)
                    status(context).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                time(context).font(.title3.weight(.semibold)).frame(maxWidth: 80)
            }
            .padding()
            .activityBackgroundTint(nil)
            .widgetURL(context.attributes.link)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { icon(context).font(.title2).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.center) {
                    VStack { name(context).font(.headline).lineLimit(1); status(context).font(.caption).foregroundStyle(.secondary) }
                }
                DynamicIslandExpandedRegion(.trailing) { time(context).frame(maxWidth: 64).padding(.trailing, 4) }
            } compactLeading: {
                icon(context)
            } compactTrailing: {
                time(context).frame(maxWidth: 44)
            } minimal: {
                icon(context)
            }
            .widgetURL(context.attributes.link)
        }
    }

    private typealias Context = ActivityViewContext<SessionAttributes>
    private func icon(_ c: Context) -> some View {
        Image(systemName: c.attributes.terminal ? "terminal" : "desktopcomputer").foregroundStyle(Color("AccentColor")).accessibilityHidden(true)
    }
    private func name(_ c: Context) -> Text { c.attributes.mac.map { Text($0) } ?? Text("Your Mac") }
    private func status(_ c: Context) -> Text {
        switch c.state.phase {
        case .connected: return Text("Connected")
        case .away: return Text("Paused. Tap to go back.")
        case .running: return Text("Terminal left running. Tap to go back.")
        }
    }
    private func time(_ c: Context) -> some View {
        Text(timerInterval: c.state.since...c.state.since.addingTimeInterval(8 * 3600), countsDown: false)
            .monospacedDigit().multilineTextAlignment(.trailing)
    }
}
