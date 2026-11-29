import BookmaniaCore
import SwiftUI
import UIKit

/// The grid size of the library's and the sources' cover grids (GridSize: the same setting and steps as Android's
/// display options slider), shared by both screens.
@MainActor final class CoverGridModel: ObservableObject {
    static let shared = CoverGridModel()

    @Published private(set) var gridSize: Float
    private let preferences = LibraryPreferences(AppEnvironment.shared.preferences)

    private init() { gridSize = preferences.gridSize }

    func set(_ value: Float) {
        preferences.gridSize = value
        gridSize = preferences.gridSize
    }
}

/// Space between the covers of the grids, across and down (before 1.5.0: 16 and 20 in the library, 12 and 16 in
/// sources).
enum CoverGrid {
    static let spacing: CGFloat = 20
    static let rowSpacing: CGFloat = 24
}

/// A scroll view of covers in a grid that two fingers resize (Bookmania): while they pinch, the covers follow them;
/// when the fingers are lifted, the grid snaps to the step of the grid size whose covers come nearest
/// (GridSize.snapColumns) and keeps it. `content` gets the grid's columns.
struct CoverGridScrollView<Content: View>: View {
    @ObservedObject private var grid = CoverGridModel.shared
    private let content: ([GridItem]) -> Content
    @State private var scale: CGFloat = 1
    @State private var anchor: UnitPoint = .center
    @State private var pinch: Pinch?
    /// Counts the changes of where a pinch would snap: a tick each time.
    @State private var ticks = 0

    private struct Pinch {
        let columns: Int
        let stepColumns: [Int]
        var target: Int
    }

    init(@ViewBuilder content: @escaping ([GridItem]) -> Content) {
        self.content = content
    }

    var body: some View {
        // The width in the same layout pass (a measurement reported afterwards left the grid empty in the UI test).
        GeometryReader { proxy in
            let size = proxy.size
            let columns = GridSize.columns(grid.gridSize, width: Double(size.width))
            ScrollView {
                content(Array(repeating: GridItem(.flexible(), spacing: CoverGrid.spacing, alignment: .top), count: columns))
            }
            .scaleEffect(scale, anchor: anchor)
            .gesture(PinchRecognizer(
                changed: { magnification, location in pinchChanged(magnification, at: location, columns: columns, size: size) },
                ended: { completed in pinchEnded(completed) }
            ))
        }
        .sensoryFeedback(.selection, trigger: ticks)
    }

    private func pinchChanged(_ magnification: CGFloat, at location: CGPoint, columns: Int, size: CGSize) {
        var current = pinch
            ?? Pinch(columns: columns, stepColumns: GridSize.stepColumns(width: Double(size.width)), target: columns)
        if pinch == nil, size.width > 0, size.height > 0 {
            anchor = UnitPoint(x: location.x / size.width, y: location.y / size.height)
        }
        // The covers follow the fingers, a little past the smallest and the largest step at most.
        let smallest = Double(current.columns) / Double(current.stepColumns.max() ?? current.columns)
        let largest = Double(current.columns) / Double(current.stepColumns.min() ?? current.columns)
        let followed = min(max(Double(magnification), smallest * 0.85), largest * 1.15)
        scale = CGFloat(followed)
        let target = GridSize.snapColumns(current.columns, scale: followed, candidates: current.stepColumns)
        if target != current.target {
            current.target = target
            ticks += 1
        }
        pinch = current
    }

    /// The fingers were lifted (`completed`) or the pinch was cancelled: snap, or only go back.
    private func pinchEnded(_ completed: Bool) {
        if completed, let ended = pinch, ended.target != ended.columns,
           let size = GridSize.gridSize(for: ended.target, current: grid.gridSize, stepColumns: ended.stepColumns) {
            grid.set(size)
        }
        pinch = nil
        withAnimation(.snappy(duration: 0.25)) { scale = 1 }
    }
}

/// Two fingers pinching, recognized by UIKit together with the scroll view's own pan: a SwiftUI MagnifyGesture on
/// the scroll view stopped answering once the grid could scroll (the UI test: the second pinch did nothing).
/// `changed` gets the scale since the fingers touched and their middle in the view's own coordinates; `ended` gets
/// whether the fingers were lifted (false: the pinch was cancelled).
struct PinchRecognizer: UIGestureRecognizerRepresentable {
    let changed: (CGFloat, CGPoint) -> Void
    let ended: (Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let recognizer = UIPinchGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            changed(recognizer.scale, context.converter.localLocation)
        case .ended:
            ended(true)
        case .cancelled, .failed:
            ended(false)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
