import SwiftUI
import Combine

// §6 — the app's motion vocabulary.
//
// ONE timer drives all ambient motion, and it is explicitly owned:
// `MotionPulse.shared` is started when the panel opens and stopped when it
// closes. That is the whole answer to the spec's rule — "nothing that spins a
// timer when the app is idle." The panel is the only place ambient motion is
// visible, so when the panel is shut there is nothing to drive and no timer
// exists. Views never own a clock; they read a beat number and derive from it,
// which means seven swaying trees cost one wake-up per beat, not seven.
//
// This deliberately mirrors `IconAnimator` in Theme.swift (tolerance-set
// timer, tolerance = interval * 0.25 so the run loop can coalesce fires,
// added in .common mode so it keeps firing while the user drags a scrollbar).
// It lives here rather than in Theme.swift because Theme.swift is shared
// byte-for-byte with Symbol Salad and DailyTasks, and neither has a forest.
//
// WHY THE SWAY IS A SPRITE SWAP AND NOT A TRANSFORM: `PixelSprite.image`
// caches by a key that already includes `sway`, and `Species.image` folds the
// crown offset into that key. So a sway frame is a dictionary hit after the
// first pass — the pixels are drawn once per (species, stage, sway) and then
// only re-composited. Nothing regenerates a grid on a beat.

// MARK: - The pulse

/// The single ambient clock. Started with the panel, stopped with it.
final class MotionPulse: ObservableObject {
    static let shared = MotionPulse()

    /// Increments once per beat. Views derive sway from this; they never start
    /// a clock of their own.
    @Published private(set) var beat: Int = 0

    private var timer: Timer?
    private let interval: TimeInterval

    init(interval: TimeInterval = 0.9) {
        self.interval = interval
    }

    /// True while a clock exists. The SelfTest asserts this is false once the
    /// panel closes — "nothing that spins a timer when the app is idle" is a
    /// claim, and this is how it gets checked rather than assumed.
    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            // The timer is added to the main run loop, so this closure is
            // already on the main thread — the same guarantee IconAnimator
            // relies on.
            self.beat &+= 1
        }
        // Tolerance lets the run loop coalesce fires instead of waking tightly.
        t.tolerance = interval * 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

/// §3b: the clock behind a hovered tree's rustle.
///
/// Deliberately NOT the shared `MotionPulse`. The wind sway runs whenever
/// the panel is open because the whole forest is meant to breathe together;
/// a rustle belongs to ONE tree under ONE pointer, so it needs its own clock
/// that exists only while that tree is hovered. Seven trees sharing the wind
/// pulse costs one timer all day; seven hover clocks would cost seven — but
/// only one hover is possible at a time, so this is one timer, and it is
/// zero whenever the pointer is anywhere else.
///
/// Same discipline as `MotionPulse`: a run-loop timer with tolerance so the
/// loop can coalesce fires, and an `isRunning` the SelfTest can assert on.
final class RustlePulse: ObservableObject {
    static let shared = RustlePulse()

    /// Index into `Motion.rustleFrames`. Views read this to pick a frame;
    /// they never start a clock of their own.
    @Published private(set) var frame: Int = 0

    private var timer: Timer?
    private let interval: TimeInterval

    /// Quicker than the wind's 0.9 s beat: a rustle is a gust, not a breeze.
    init(interval: TimeInterval = 0.16) {
        self.interval = interval
    }

    /// True while a clock exists. The SelfTest asserts this is false once the
    /// pointer leaves — "the rustle stops when you stop hovering" is a claim,
    /// and this is how it gets checked rather than assumed.
    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            let n = Motion.rustleFrames.count
            guard n > 0 else { return }
            // Wrapped, not accumulated: an unbounded counter would drift the
            // frame index far enough to overflow after a long hover.
            self.frame = (self.frame + 1) % n
        }
        t.tolerance = interval * 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        // Back to rest, so a second hover starts from stillness instead of
        // mid-shake.
        frame = 0
    }
}

// MARK: - The curves and the sway

enum Motion {
    /// A four-phase sway: rest, right, rest, left. Two frames of travel with a
    /// rest at each extreme, so the tree settles instead of vibrating.
    static let swayFrames: [Int] = [0, 1, 0, -1]

    /// §3b: a rustle for a hovered tree. Deliberately the SAME one-pixel
    /// crown displacement as the wind sway — a wider swing would shear the
    /// crown off the trunk — but run at a quicker tempo and with a doubled
    /// beat, so it reads as a shake rather than a slow swing. Same system,
    /// different tempo: that is what keeps it cheap and keeps the trunk
    /// planted.
    static let rustleFrames: [Int] = [0, 1, 0, -1, 0, 1, -1, 0]

    static let grow = Animation.spring(response: 0.42, dampingFraction: 0.62)
    static let pressDuration: TimeInterval = 0.14
    static let press = Animation.easeOut(duration: pressDuration)
    /// Hover is a touch slower than a press: the pointer arrives faster than
    /// the eye wants to be told about it.
    static let hoverDuration: TimeInterval = 0.18
    static let hover = Animation.easeOut(duration: hoverDuration)
    static let entrance = Animation.spring(response: 0.34, dampingFraction: 0.8)

    /// Sway for one column, staggered by `lane` so the forest breathes instead
    /// of twitching in lockstep. Seven trees all swinging on the same beat
    /// reads as a glitch; the same seven on seven offsets reads as wind.
    static func sway(beat: Int, lane: Int) -> Int {
        guard !swayFrames.isEmpty else { return 0 }
        let n = swayFrames.count
        let i = (((beat + lane) % n) + n) % n
        return swayFrames[i]
    }

    /// A lane offset per column. Multiplied by 3 because the frame count is 4:
    /// 3 is coprime with 4, so seven columns walk through all four phases
    /// instead of collapsing onto two of them.
    static func lane(_ index: Int) -> Int { index * 3 }
}

// MARK: - Modifiers

/// Reads the shared pulse and hands the beat to its content.
struct PulseReader<Content: View>: View {
    @ObservedObject private var pulse = MotionPulse.shared
    @ViewBuilder private let content: (Int) -> Content

    init(@ViewBuilder _ content: @escaping (Int) -> Content) {
        self.content = content
    }

    var body: some View {
        content(pulse.beat)
    }
}

/// Pops a sprite when the stage it represents changes.
///
/// Keyed on identity rather than animated from a `@State` scale. Two state
/// mutations in one run-loop turn coalesce — SwiftUI diffs the old value
/// against the new one, sees no change, and animates nothing — so the obvious
/// "drop the scale then spring it back" approach silently does nothing.
/// Changing `.id` instead makes the sprite a NEW view, which runs its
/// transition. That is a real grow-from-small pop, and it fires on the stage
/// change alone: the sway alters the image but not the identity, so an idle
/// swaying tree never pops. That separation is the point — motion you can see
/// all day and motion that marks an event have to be different mechanisms.
struct GrowthPop: ViewModifier {
    let stage: Int

    func body(content: Content) -> some View {
        content
            .id(stage)
            .transition(.scale(scale: 0.84).combined(with: .opacity))
            .animation(Motion.grow, value: stage)
    }
}

extension View {
    func growthPop(stage: Int) -> some View {
        modifier(GrowthPop(stage: stage))
    }
}

/// Button-press feedback: a slight sink and dim while held.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// Hover feedback for a row or menu item: it warms, leans a point or two
/// toward the pointer, and lifts off the card.
///
/// A flat colour swap on a dark panel reads as a rendering bug — you cannot
/// tell whether the row is selected or the theme is broken. A small motion
/// says "this is the one under the pointer" without asking the eye to
/// decode a hue, which matters here because a menu is often eight rows of
/// the same shape.
///
/// Cheap by construction. `.onHover` fires only on enter and on exit, so the
/// work is one transition and then nothing at all: no timer, no ticking
/// state, no redraw while the pointer rests. Put it on every row — an idle
/// list costs the same as it did before.
struct HoverRow: ViewModifier {
    /// Extra inset so the wash has room to breathe. Zero by default: the rows
    /// already carry their own padding and the cards were measured at these
    /// widths, so growing them here would shift the layout.
    var inset: CGFloat = 0
    /// How far the row leans toward the pointer. A nudge, not a slide.
    var lean: CGFloat = 2

    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(inset)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusChip)
                    .fill(Theme.surfaceHi.opacity(hovering ? 0.9 : 0))
            )
            .offset(x: hovering ? lean : 0)
            .shadow(color: .black.opacity(hovering ? 0.3 : 0), radius: 3, y: 1)
            .contentShape(Rectangle())
            .onHover { inside in
                guard inside != hovering else { return }
                withAnimation(Motion.hover) { hovering = inside }
            }
    }
}

extension View {
    /// Hover feedback for a row: warms, leans and lifts while the pointer is
    /// over it, and is completely inert otherwise.
    func hoverRow(inset: CGFloat = 0, lean: CGFloat = 2) -> some View {
        modifier(HoverRow(inset: inset, lean: lean))
    }
}

/// Entrance for a surface that appears over something else — the context card,
/// an expanded archive row. Scales up from just under full size so the surface
/// lands rather than blinks in.
///
/// Driven by a state flip on appear, because a modifier that starts at its
/// final value has nothing to animate from.
struct Entrance: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown ? 1 : 0.94)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(Motion.entrance) { shown = true }
            }
    }
}

extension View {
    func entrance() -> some View {
        modifier(Entrance())
    }
}