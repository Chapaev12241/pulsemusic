import SwiftUI

extension View {
    @ViewBuilder func pulsePage<Item: Identifiable, Content: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, content: content)
        #else
        sheet(item: item, content: content)
        #endif
    }
    @ViewBuilder func pulsePage<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        sheet(isPresented: isPresented, content: content)
        #endif
    }
}

private struct PulseEdgeBack: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var distance: CGFloat = 0
    func body(content: Content) -> some View {
        #if os(iOS)
        content.offset(x: distance)
            .simultaneousGesture(DragGesture(minimumDistance: 16, coordinateSpace: .global)
                .onChanged { value in
                    guard value.startLocation.x < 28, value.translation.width > abs(value.translation.height) else { return }
                    distance = max(0, value.translation.width)
                }
                .onEnded { value in
                    let shouldClose = value.startLocation.x < 28 && distance > 60 && value.predictedEndTranslation.width > 140
                    withAnimation(reducedMotion ? nil : .spring(response: 0.3, dampingFraction: 0.9)) { distance = 0 }
                    if shouldClose { dismiss() }
                })
        #else
        content
        #endif
    }
}
extension View { func pulseEdgeBack() -> some View { modifier(PulseEdgeBack()) } }
