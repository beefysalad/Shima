import SwiftUI
import ShimaCore

enum FocusColors {
    static let focus = Color(red: 224 / 255, green: 122 / 255, blue: 79 / 255)
    static let rest = Color(red: 91 / 255, green: 209 / 255, blue: 139 / 255)
    static func color(for phase: FocusPhase) -> Color { phase.isBreak ? rest : focus }
}

/// The Focus section as drawn in mockup/index.html (Focus timer): a progress ring with the time, and on the right the
/// phase, the session dots, Start / Skip / Reset and the next phase. Mounted only while the section is open; the ring
/// redraws once a second only while a phase runs.
struct FocusContent: View {
    let service: FocusService

    private let ink2 = Color.white.opacity(0.62)
    private let ink3 = Color.white.opacity(0.52)
    private let track = Color.white.opacity(0.10)
    private let fill = Color.white.opacity(0.10)

    var body: some View {
        let timer = service.timer
        let tint = FocusColors.color(for: timer.phase)
        HStack(spacing: 22) {
            ring(timer, tint: tint)
            side(timer, tint: tint)
        }
        .padding(.leading, 26)
        .frame(width: IslandLayout.expanded.width - 28, height: IslandLayout.expanded.height - 34, alignment: .leading)
        .foregroundStyle(.white)
        .offset(y: 34)
        .frame(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height, alignment: .topLeading)
    }

    private func ring(_ timer: FocusTimer, tint: Color) -> some View {
        Group {
            if timer.status == .running {
                TimelineView(.periodic(from: .now, by: 1)) { _ in ringBody(timer, tint: tint) }
            } else {
                ringBody(timer, tint: tint)
            }
        }
        .frame(width: 118, height: 118)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(timer.accessibilitySummary)
        .accessibilityValue(timer.statusWord)
    }

    private func ringBody(_ timer: FocusTimer, tint: Color) -> some View {
        let left = timer.remaining
        return ZStack {
            Circle().stroke(track, lineWidth: 6)
            Circle().trim(from: 0, to: timer.duration > 0 ? CGFloat(left / timer.duration) : 0)
                .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(timer.isActive ? 1 : 0.35)
                .animation(.linear(duration: 0.9), value: timer.isActive ? left.rounded(.up) : -1)
            VStack(spacing: 4) {
                Text(FocusText.clock(left)).font(.system(size: 27, weight: .semibold, design: .monospaced)).monospacedDigit()
                Text(timer.statusWord).font(.system(size: 10.5)).foregroundStyle(ink2)
            }
        }
        .padding(3)
    }

    private func side(_ timer: FocusTimer, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Text(timer.phase.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(tint)
                Text(timer.caption).font(.system(size: 11, weight: .medium)).foregroundStyle(ink3)
            }
            .lineLimit(1)
            dots(timer)
            buttons(timer, tint: tint)
            Group {
                if let line = service.statusLine {
                    HStack(spacing: 6) {
                        Circle().fill(line.resting ? FocusColors.rest : FocusColors.focus).frame(width: 6, height: 6)
                        Text("\(line.title) · \(line.subtitle)").foregroundStyle(.white)
                    }
                } else {
                    Text(timer.nextLine).foregroundStyle(ink3)
                }
            }
            .font(.system(size: 10.5)).lineLimit(1)
        }
        .frame(width: 250, alignment: .leading)
    }

    private func dots(_ timer: FocusTimer) -> some View {
        let total = timer.settings.sessionsBeforeLongBreak
        return HStack(spacing: 7) {
            ForEach(0..<total, id: \.self) { i in
                let done = i < timer.completedFocusSessions
                let current = timer.phase == .focus && i == timer.completedFocusSessions
                Circle()
                    .fill(done ? FocusColors.focus : Color.clear)
                    .overlay(Circle().strokeBorder(done || current ? FocusColors.focus : ink3, lineWidth: 1.3))
                    .overlay(Circle().stroke(FocusColors.focus.opacity(current ? 0.22 : 0), lineWidth: 3).padding(-1.5))
                    .frame(width: 9, height: 9)
            }
            Text(timer.dotsLabel).font(.system(size: 10.5)).foregroundStyle(ink3).padding(.leading, 4).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(timer.dotsLabel)
    }

    private func buttons(_ timer: FocusTimer, tint: Color) -> some View {
        HStack(spacing: 6) {
            button(timer.mainButtonTitle, symbol: timer.status == .running ? "pause.fill" : "play.fill", width: 110, main: tint) { service.toggle() }
            button("Skip", symbol: "forward.end.fill", width: 64, label: "Skip to the next phase") { service.skip() }
            button("Reset", symbol: "arrow.counterclockwise", width: 64, label: "Back to the start of this phase") { service.reset() }
        }
    }

    private func button(_ title: String, symbol: String, width: CGFloat, main: Color? = nil, label: String? = nil,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
                Text(title).font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(main != nil ? Color(red: 23 / 255, green: 18 / 255, blue: 15 / 255) : Color.white)
            .frame(width: width, height: 34)
            .background(main ?? fill, in: RoundedRectangle(cornerRadius: 11))
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? title)
    }
}

/// The collapsed island's countdown, in the right wing. Ticks once a second only while a phase runs.
struct FocusCountdown: View {
    let timer: FocusTimer

    var body: some View {
        Group {
            if timer.status == .running {
                TimelineView(.periodic(from: .now, by: 1)) { _ in text }
            } else {
                text.opacity(0.55)
            }
        }
        .accessibilityHidden(true)
    }

    private var text: some View {
        Text(FocusText.clock(timer.remaining))
            .font(.system(size: 11.5, weight: .semibold, design: .monospaced)).monospacedDigit()
            .foregroundStyle(FocusColors.color(for: timer.phase))
            .lineLimit(1).fixedSize()
    }
}

struct FocusSettingsContent: View {
    let model: SettingsModel

    var body: some View {
        let s = model.focusSettings
        VStack(alignment: .leading, spacing: 18) {
            group("Lengths") {
                VStack(alignment: .leading, spacing: 12) {
                    lengthRow("Focus", minutes: s.focusMinutes, range: 5...60, step: 5) { v in edit { $0.focusMinutes = v } }
                    Divider()
                    lengthRow("Short break", minutes: s.shortBreakMinutes, range: 1...15, step: 1) { v in edit { $0.shortBreakMinutes = v } }
                    Divider()
                    lengthRow("Long break", minutes: s.longBreakMinutes, range: 5...30, step: 5) { v in edit { $0.longBreakMinutes = v } }
                    Divider()
                    HStack {
                        Text("Focus sessions before a long break").font(.system(size: 13, weight: .medium))
                        Spacer()
                        Picker("Sessions", selection: Binding(get: { s.sessionsBeforeLongBreak }, set: { v in edit { $0.sessionsBeforeLongBreak = v } })) {
                            ForEach(3...6, id: \.self) { Text("\($0)").tag($0) }
                        }
                        .labelsHidden().pickerStyle(.segmented).frame(width: 160)
                    }
                    Text("A phase that is running keeps its length until it ends.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            group("Behaviour") {
                VStack(alignment: .leading, spacing: 12) {
                    toggle("Show the countdown on the collapsed island", detail: "Remaining time in the right wing while a session runs.",
                           isOn: s.showCollapsedCountdown) { v in edit { $0.showCollapsedCountdown = v } }
                    Divider()
                    toggle("Sound when a phase ends", detail: nil, isOn: s.playCompletionSound) { v in edit { $0.playCompletionSound = v } }
                    Divider()
                    toggle("Start the next phase automatically", detail: "Off by default: the timer waits for you.",
                           isOn: s.autoStartNextPhase) { v in edit { $0.autoStartNextPhase = v } }
                }
            }
        }
    }

    private func edit(_ change: (inout FocusTimerSettings) -> Void) {
        var next = model.focusSettings
        change(&next)
        model.setFocusSettings(FocusTimerSettings(focusMinutes: next.focusMinutes, shortBreakMinutes: next.shortBreakMinutes,
            longBreakMinutes: next.longBreakMinutes, sessionsBeforeLongBreak: next.sessionsBeforeLongBreak,
            showCollapsedCountdown: next.showCollapsedCountdown, playCompletionSound: next.playCompletionSound,
            autoStartNextPhase: next.autoStartNextPhase))
    }

    private func lengthRow(_ title: String, minutes: Int, range: ClosedRange<Int>, step: Int, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 13, weight: .medium)).frame(width: 110, alignment: .leading)
            Slider(value: Binding(get: { Double(minutes) }, set: { set(Int($0.rounded())) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step))
                .accessibilityLabel("\(title) length")
            Text("\(minutes) min").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
        }
    }

    private func toggle(_ title: String, detail: String?, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 2)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color(red: 50 / 255, green: 50 / 255, blue: 52 / 255), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
