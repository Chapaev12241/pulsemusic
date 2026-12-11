import SwiftUI
#if os(iOS)
import UIKit

struct PulseIconChoice: Identifiable {
    let id: String
    let title: String
    let color: Color
    var alternateName: String? { id == "default" ? nil : id }
    static let all: [Self] = [
        .init(id: "default", title: "Классика", color: Color(red: 0.76, green: 0.71, blue: 0.97)),
        .init(id: "PulseAurora", title: "Сияние", color: Color(red: 0.35, green: 0.94, blue: 0.78)),
        .init(id: "PulseWinter", title: "Новый год", color: Color(red: 0.74, green: 0.86, blue: 1))
    ]
}

struct PulseAppIconSettings: View {
    @State private var selected = UIApplication.shared.alternateIconName ?? "default"
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Иконка приложения", systemImage: "app.badge").font(PulseTheme.body(16, weight: .semibold))
            HStack(spacing: 18) {
                ForEach(PulseIconChoice.all) { choice in
                    Button { change(choice) } label: {
                        VStack(spacing: 9) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.065))
                                Circle().fill(choice.color).padding(10)
                                Text("p").font(.system(size: 48, weight: .black, design: .rounded)).foregroundStyle(Color(white: 0.065)).offset(y: -2)
                                if choice.id == "PulseWinter" {
                                    Image(systemName: "sparkle").font(.system(size: 16, weight: .bold)).foregroundStyle(.white).offset(x: 22, y: -23)
                                }
                            }.frame(width: 68, height: 68)
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(selected == choice.id ? choice.color : .clear, lineWidth: 2))
                            Text(choice.title).font(PulseTheme.body(11, weight: selected == choice.id ? .bold : .regular))
                            Image(systemName: selected == choice.id ? "checkmark.circle.fill" : "circle").foregroundStyle(choice.color)
                        }.frame(maxWidth: .infinity)
                    }.buttonStyle(.plain).disabled(busy || !UIApplication.shared.supportsAlternateIcons)
                }
            }
            if let error { Text(error).font(PulseTheme.body(12)).foregroundStyle(.red) }
        }.padding(22).pulseGlass(cornerRadius: 22)
    }
    private func change(_ choice: PulseIconChoice) {
        guard !busy, selected != choice.id else { return }
        busy = true; error = nil
        UIApplication.shared.setAlternateIconName(choice.alternateName) { failure in
            DispatchQueue.main.async {
                busy = false
                if failure != nil { error = "Не удалось сменить иконку. Попробуй ещё раз." }
                selected = UIApplication.shared.alternateIconName ?? "default"
            }
        }
    }
}
#endif
