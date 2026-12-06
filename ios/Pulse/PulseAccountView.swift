import SwiftUI

struct PulseAccountView: View {
    @EnvironmentObject private var store: PulseStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pulseReducedMotion) private var reducedMotion
    @Namespace private var sectionAnimation
    @State private var section = 0
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if store.signedIn {
                    HStack(spacing: 4) {
                        accountTab("Профиль", symbol: "person.crop.circle", value: 0)
                        accountTab("Общение", symbol: "bubble.left.and.bubble.right", value: 1)
                        accountTab("Настройки", symbol: "slider.horizontal.3", value: 2)
                    }.padding(5).background(PulseTheme.panel, in: Capsule()).padding(.horizontal, 20).padding(.vertical, 14)
                    Group {
                        if section == 0 { PulseProfileView(store: store) }
                        else if section == 1 { PulseFriendsView(social: store.social) }
                        else { PulseSettingsView(store: store) }
                    }.transition(.opacity)
                } else { PulseLoginView(store: store) }
            }
            .background(PulseAmbientBackground())
            .animation(reducedMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: section)
            .navigationTitle(store.signedIn ? "Мой Pulse" : "Аккаунт Pulse")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 690, height: 650)
        #endif
    }
    private func accountTab(_ title: String, symbol: String, value: Int) -> some View {
        Button { section = value } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 14))
                Text(title).font(PulseTheme.body(12, weight: section == value ? .semibold : .medium))
            }.frame(maxWidth: .infinity).frame(height: 42)
                .foregroundStyle(section == value ? Color.white : PulseTheme.muted)
                .background {
                    if section == value { Capsule().fill(PulseTheme.raised).matchedGeometryEffect(id: "account-tab", in: sectionAnimation) }
                }
        }.buttonStyle(PulseTactileButton()).accessibilityValue(section == value ? "Выбрано" : "")
    }
}
struct PulseLoginView: View {
    @ObservedObject var store: PulseStore
    @Environment(\.pulseReducedMotion) private var reducedMotion
    @State private var register = false
    @State private var resetting = false
    @State private var email = ""
    @State private var password = ""
    @State private var name = ""
    @State private var code = ""
    @State private var challenge: String?
    @State private var message: String?
    @State private var busy = false
    private struct Challenge: Decodable { let challengeId: String }
    private var title: String {
        if challenge != nil { return "Проверь почту." }
        if resetting { return "Вернём доступ." }
        return register ? "Твоя музыка\nначинается здесь." : "Твой Pulse.\nТвоя волна."
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Spacer(minLength: 35)
                Text("Pulse").font(PulseTheme.heading(54)).foregroundStyle(.white)
                Text(title).font(PulseTheme.display(36)).minimumScaleFactor(0.75)
                Text(challenge != nil ? "Код отправлен на " + email : "Вся твоя музыка. На каждом устройстве.")
                    .font(PulseTheme.body(15)).foregroundStyle(PulseTheme.muted)
                VStack(spacing: 16) {
                    if challenge == nil {
                        if register { field("Как тебя называть?") { TextField("Имя", text: $name) } }
                        field("Почта") {
                            TextField("name@example.com", text: $email)
                            #if os(iOS)
                                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.emailAddress)
                            #endif
                        }
                    } else {
                        field("Код из письма") {
                            TextField("000000", text: $code).textContentType(.oneTimeCode)
                            #if os(iOS)
                                .keyboardType(.numberPad)
                            #endif
                        }
                    }
                    if (!resetting && challenge == nil) || (resetting && challenge != nil) {
                        field(resetting ? "Новый пароль" : "Пароль") {
                            SecureField("От 8 символов", text: $password).textContentType(register || resetting ? .newPassword : .password)
                        }
                    }
                    if let message { Text(message).font(PulseTheme.body(13)).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading) }
                    Button(action: submit) {
                        HStack {
                            if busy { ProgressView() }
                            Text(challenge == nil ? "Получить код" : resetting ? "Сохранить пароль" : "Подтвердить и войти")
                        }.frame(maxWidth: .infinity)
                    }.buttonStyle(PulsePrimaryButton()).disabled(busy || !valid)
                    if challenge == nil && !register && !resetting {
                        Button("Забыл пароль?") { resetting = true; password = ""; message = nil }.foregroundStyle(PulseTheme.muted)
                    }
                    Button(challenge != nil || resetting ? "Назад" : register ? "Уже есть аккаунт? Войти" : "Создать аккаунт") {
                        if challenge != nil { challenge = nil; code = "" }
                        else if resetting { resetting = false }
                        else { register.toggle() }
                        message = nil
                    }.disabled(busy).foregroundStyle(.white)
                }.padding(22).background(.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 26))
                Spacer(minLength: 30)
            }.padding(24).frame(maxWidth: 480).frame(maxWidth: .infinity)
        }.background(PulseLoginBackdrop())
            .animation(reducedMotion ? nil : .easeInOut(duration: 0.3), value: title)
    }
    private var valid: Bool {
        if challenge != nil { return code.count == 6 && code.allSatisfy(\.isNumber) && (!resetting || (8...200).contains(password.count)) }
        return email.contains("@") && email.count <= 254 && (resetting || (8...200).contains(password.count)) && (!register || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    private func submit() {
        guard valid, !busy else { return }
        busy = true; message = nil
        Task {
            defer { busy = false }
            do {
                if let challenge {
                    if resetting {
                        let _: PulseOK = try await PulseAPI.request("api/auth/code/verify", method: "POST", body: PulseAPI.json(["challengeId": challenge, "code": code, "password": password]))
                        self.challenge = nil; resetting = false; password = ""; code = ""; message = "Пароль обновлён. Войди с новым паролем."
                    } else {
                        let success = await store.signIn(email: email, password: password, name: name, register: register, challengeId: challenge, code: code)
                        if success { password = ""; code = "" }
                        else { message = store.error; store.error = nil }
                    }
                } else {
                    email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let result: Challenge = try await PulseAPI.request("api/auth/code/start", method: "POST", body: PulseAPI.json(["email": email, "password": password, "name": name, "purpose": resetting ? "reset" : register ? "register" : "login"]))
                    challenge = result.challengeId; code = ""
                }
            } catch { message = error.localizedDescription }
        }
    }
    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
            content().textFieldStyle(.plain).font(PulseTheme.body(16)).padding(16)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

private struct PulseLoginBackdrop: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @AppStorage("pulse_reduce_motion") private var appReducedMotion = false
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: phase != .active || reducedMotion || appReducedMotion)) { timeline in
            let time = reducedMotion || appReducedMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate * 0.22
            GeometryReader { geometry in
                ZStack {
                    Color.black
                    Ellipse().fill(Color.purple.opacity(0.5))
                        .frame(width: geometry.size.width * 1.3, height: 420)
                        .offset(x: sin(time) * 90, y: -200 + cos(time) * 100)
                    Ellipse().fill(PulseTheme.accent.opacity(0.3))
                        .frame(width: geometry.size.width * 1.2, height: 420)
                        .offset(x: cos(time) * 80, y: 200 + sin(time) * 100)
                }.blur(radius: 70)
                    .overlay(Color.black.opacity(0.25))
                    .frame(width: geometry.size.width, height: geometry.size.height).clipped()
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
