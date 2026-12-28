import SwiftUI

extension View {
    /// Liquid Glass on macOS 26 and later, and a plain tinted fill on older versions. It becomes more solid by itself when Reduce Transparency is on.
    @ViewBuilder func glass<S: InsettableShape>(_ shape: S, tint: Color? = nil, press: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { glassEffect(Glass.regular.tint(tint).interactive(press), in: shape) } else { plainGlass(shape, tint) }
        #else
        plainGlass(shape, tint)
        #endif
    }
    private func plainGlass<S: InsettableShape>(_ shape: S, _ tint: Color?) -> some View {
        background(tint ?? Color(hex: 0x0A2C66), in: shape).overlay(shape.strokeBorder(.white.opacity(0.18))) }
}

/// Lets neighbouring pieces of glass blend into each other.
struct GlassGroup<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { GlassEffectContainer(spacing: 10) { content } } else { content }
        #else
        content
        #endif
    }
}

/// A floating glass bar of choices. The highlight slides to the one you pick.
struct GlassTabs<T: Hashable>: View {
    let items: [T], title: (T) -> String
    @Binding var pick: T
    var keys = false
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) var still
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element) { i, x in
                let b = Button { withAnimation(still ? nil : .spring(duration: 0.35)) { pick = x } } label: {
                    Text(title(x)).font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(pick == x ? 1 : 0.8)).lineLimit(1).fixedSize().padding(.horizontal, 14).frame(height: 30)
                        .background { if pick == x { Capsule().fill(Color.blue.opacity(0.6)).matchedGeometryEffect(id: "pick", in: space) } }.contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(pick == x ? .isSelected : [])
                if keys { b.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))) } else { b }
            }
        }.padding(4).glass(Capsule(), tint: Color.base.opacity(0.55))
    }
}
