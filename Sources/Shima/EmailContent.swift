import SwiftUI
import ShimaCore

struct EmailContent: View {
    let service: EmailService
    private var model: EmailCoordinator { service.coordinator }
    private let blue = Color(red: 77 / 255, green: 163 / 255, blue: 1)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch model.status {
            case .disconnected:
                center("Connect your inbox", detail: model.errorMessage ?? "See new email at a glance, right here.", symbol: "envelope") {
                    Button("Connect Gmail") { model.connect() }.disabled(!model.configured)
                }
            case .connecting:
                center("Finish signing in", detail: "Continue in your browser to connect Gmail.", symbol: "arrow.up.forward.app") {
                    Button("Cancel") { model.cancelConnection() }
                }
            case .needsSignIn:
                center("Sign in again", detail: "Reconnect your account to keep checking email.", symbol: "envelope.badge") {
                    Button("Sign in again") { model.connect() }
                }
            case .loading:
                HStack { ProgressView().controlSize(.small); Text("Checking your inbox…").font(.system(size: 12)) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Loading email")
            case .ready, .offline:
                inbox
            }
        }
        .buttonStyle(.bordered)
        .tint(blue)
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.top, 42)
        .padding(.bottom, 12)
        .frame(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height)
    }

    private var inbox: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Inbox").font(.system(size: 12, weight: .semibold))
                Text("\(model.messageCount) messages").foregroundStyle(.white.opacity(0.65))
                Spacer(minLength: 0)
                if let date = model.updatedAt {
                    Text(date, style: .time).foregroundStyle(.white.opacity(0.6))
                        .accessibilityLabel("Last updated \(date.formatted(date: .omitted, time: .shortened))")
                }
                Button("Open \(model.providerName)") { service.open(model.inboxURL) }
                    .controlSize(.mini)
            }.font(.system(size: 10))
            if model.status == .offline {
                Text(model.errorMessage ?? "Offline — showing the last update")
                    .font(.system(size: 10)).foregroundStyle(.orange).lineLimit(1)
            }
            if model.messages.isEmpty {
                Spacer(minLength: 0)
                Text(model.status == .offline ? "Your inbox will appear when checking resumes." : "Your inbox is empty")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                let count = model.status == .offline ? 3 : 4
                ForEach(model.messages.prefix(count)) { message in
                    Button { service.open(message.url) } label: { row(message) }
                        .buttonStyle(EmailRowStyle())
                        .accessibilityLabel("From \(message.sender). \(message.displaySubject). \(message.received.formatted()). Opens in \(model.providerName).")
                }
                if model.messageCount > count {
                    Button("+\(model.messageCount - count) more messages · Open \(model.providerName)") { service.open(model.inboxURL) }
                        .buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(.white.opacity(0.65))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
            }
        }
    }
    private func row(_ message: EmailMessage) -> some View {
        HStack(spacing: 7) {
            Text(String(message.sender.prefix(1)).uppercased()).font(.system(size: 10, weight: .bold))
                .foregroundStyle(.black).frame(width: 21, height: 21).background(blue, in: Circle()).accessibilityHidden(true)
            Text(message.sender).font(.system(size: 11, weight: .semibold)).frame(width: 88, alignment: .leading)
            Text(message.displaySubject).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(message.received, format: .dateTime.hour().minute()).font(.system(size: 9)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.6)).frame(width: 52, alignment: .trailing)
        }
        .lineLimit(1).truncationMode(.tail).frame(height: 24)
        .opacity(model.status == .offline ? 0.7 : 1)
        .contentShape(Rectangle())
    }
    private func center<Action: View>(_ title: String, detail: String, symbol: String, @ViewBuilder action: () -> Action) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 23, weight: .light)).foregroundStyle(blue)
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(!model.configured && model.status == .disconnected ? EmailFailure.configuration.message : detail)
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
            action().controlSize(.small)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct EmailRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? Color.white.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 5))
    }
}

struct EmailSettingsContent: View {
    @Bindable var service: EmailService
    private var model: EmailCoordinator { service.coordinator }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            group("Account") {
                VStack(alignment: .leading, spacing: 10) {
                    if let account = model.account {
                        Label(account.address, systemImage: "envelope").font(.system(size: 13, weight: .medium))
                        Text("\(account.provider) · \(model.status == .needsSignIn ? "Sign in again to keep checking" : "Connected")")
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Connect your email account").font(.system(size: 13, weight: .medium))
                        Text("Read sender, subject and time of inbox mail, read and unread. Shima cannot send, archive or change your email.")
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.configured { Text(EmailFailure.configuration.message).font(.system(size: 12)).foregroundStyle(.orange) }
                    if let error = model.errorMessage { Text(error).font(.system(size: 12)).foregroundStyle(.orange) }
                    HStack {
                        if model.status == .connecting {
                            ProgressView().controlSize(.small)
                            Text("Finish signing in in your browser.").font(.system(size: 12))
                            Button("Cancel") { model.cancelConnection() }
                        } else if model.status == .needsSignIn {
                            Button("Sign in again") { model.connect() }
                            Button("Remove account", role: .destructive) { model.disconnect() }
                        } else if model.account != nil {
                            Button("Disconnect", role: .destructive) { model.disconnect() }
                        } else {
                            Button("Connect Gmail") { model.connect() }.disabled(!model.configured)
                        }
                    }
                }
            }
            group("New mail") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Email pop-ups", isOn: $service.popupsEnabled).toggleStyle(.switch)
                    Text("A short banner when email arrives. Several messages become one summary. Not shown while the island is open or busy.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Toggle("Hide sender and subject in pop-ups", isOn: $service.hideDetails).toggleStyle(.switch)
                    Text("Show only “New email” while keeping your inbox available in the Email tab.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.font(.system(size: 13))
            }
            group("Checking") {
                Text("About every minute while your Mac is awake and unlocked. Existing mail is never announced when you connect.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            content().frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(Color(red: 50 / 255, green: 50 / 255, blue: 52 / 255), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
