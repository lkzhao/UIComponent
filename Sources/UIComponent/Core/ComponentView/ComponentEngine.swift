//  Created by Luke Zhao on 8/27/20.

/// Protocol defining a delegate responsible for determining if a component engine should be reloaded.
public protocol ComponentEngineReloadDelegate: AnyObject {
    /// Asks the delegate if the component engine should be reloaded.
    /// - Parameter view: The `UIView` that is asking for permission to reload.
    /// - Returns: A Boolean value indicating whether the view should be reloaded.
    func componentEngineShouldReload(_ view: UIView) -> Bool
}

/// `ComponentEngine` is the main class that powers the rendering of components.
/// It manages a `UIView` and handles rendering the component to the view.
public final class ComponentEngine {

    /// The axes where a bounds size change should trigger a reload instead of a render-only update.
    public struct ReloadAxis: OptionSet {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        /// Trigger reloads when the bounds width changes.
        public static let x = Self(rawValue: 1 << 0)

        /// Trigger reloads when the bounds height changes.
        public static let y = Self(rawValue: 1 << 1)
    }

    /// A static weak reference to a delegate that decides if a component engine should reload.
    public static weak var reloadDelegate: ComponentEngineReloadDelegate?

    private static let asyncLayoutQueue = DispatchQueue(label: "com.component.layout", qos: .userInteractive)

    /// A flag indicating whether the layout should be performed asynchronously on a background thread
    public var asyncLayout = false

    /// The view that is managed by this engine.
    weak var view: UIView?

    /// The component that will be rendered.
    public var component: (any Component)? {
        didSet { setNeedsReload() }
    }

    /// The default animator for the components rendered by this engine.
    public var animator: Animator = BaseAnimator() {
        didSet { setNeedsRender() }
    }

    /// The axes where a bounds size change should trigger a reload.
    /// By default, changes on either axis trigger a reload.
    public var reloadOnSizeChangeAxes: ReloadAxis = [.x, .y]

    /// A closure that adjusts the content offset after the layout is finished, but before any view is rendered.
    public var nextContentOffsetAdjustFn: (() -> CGPoint)?

    /// Whether a new engine snaps the frames of the views it places to whole pixels. Off by default.
    ///
    /// An engine made by UIComponent itself, such as the one inside a `.view()`, takes this value, so turning it on
    /// here turns it on everywhere. Set it before any view is rendered.
    public static var defaultSnapsToPixels = false

    /// Whether this engine snaps the frames of the views it places to whole pixels.
    ///
    /// Layout often lands views between pixels: a text's measured height, a stack that spreads its items evenly, an
    /// item centered in an odd space. Core Animation then draws a rounded view's corners where the view really is but
    /// cuts its edges at whole pixels, so a circle between pixels loses a sliver on its right or bottom. With this on,
    /// each view's origin goes to the nearest pixel and its size is rounded up to whole pixels, never down, so what was
    /// measured to fit (a line of text) still fits. Layout itself is unchanged: only the frames given to views move,
    /// by less than a pixel. Starts as `defaultSnapsToPixels`.
    public var snapsToPixels = ComponentEngine.defaultSnapsToPixels {
        didSet {
            guard snapsToPixels != oldValue else { return }
            setNeedsRender()
        }
    }

    /// Toggle to use the pre-IDDiff render pipeline.
    public var useLegacyRenderingMode = false {
        didSet { setNeedsRender() }
    }

    /// The current `RenderNode`. This is `nil` before the layout is done.
    public private(set) var renderNode: (any RenderNode)?

    /// Only render the renderNode, skipping layout.
    public private(set) var renderOnly: Bool = false

    /// Internal state to track if a reload is needed.
    public private(set) var needsReload = true

    /// Internal state to track if a render is needed.
    public private(set) var needsRender = false

    /// The number of times the view has been reloaded.
    public private(set) var reloadCount = 0

    /// Internal state to track if the engine is currently rendering.
    public private(set) var isRendering = false

    /// Internal state to track if the engine is currently reloading.
    public private(set) var isReloading = false

    /// A computed property to determine if reloading is allowed by consulting the `reloadDelegate`.
    var allowReload: Bool {
        guard let view, let reloadDelegate = Self.reloadDelegate else { return true }
        return reloadDelegate.componentEngineShouldReload(view)
    }

    /// Insets for the visible frame. This will be applied to the `visibleFrame` used to retrieve views for the viewport.
    public var visibleFrameInsets: UIEdgeInsets = .zero

    /// A flag indicating whether this engine has rendered at least once.
    public var hasReloaded: Bool { reloadCount > 0 }

    /// An array of visible views on the screen.
    public private(set) var visibleViews: [UIView] = []

    /// An array of `Renderable` objects corresponding to the visible views.
    public private(set) var visibleRenderables: [Renderable] = []

    /// The bounds of the view during the last reload.
    public private(set) var lastRenderBounds: CGRect = .zero

    /// The change in content offset since the last reload.
    public private(set) var contentOffsetDelta: CGPoint = .zero

    /// A closure that is called after the first reload.
    public var onFirstReload: ((UIView) -> Void)?

    /// A view used to support zooming. Setting a `contentView` will render all views inside the content view.
    public var contentView: UIView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let contentView {
                view?.addSubview(contentView)
            }
        }
    }

    /// A Boolean value that determines if the content view should be centered vertically.
    public var centerContentViewVertically = false
    
    /// A Boolean value that determines if the content view should be centered horizontally.
    public var centerContentViewHorizontally = true

    /// The size of the content within the view.
    public private(set) var contentSize: CGSize = .zero {
        didSet {
            guard contentSize != oldValue else { return }
            (view as? UIScrollView)?.contentSize = contentSize
        }
    }
    
    /// The offset of the scrolled content.
    var contentOffset: CGPoint {
        get { view?.bounds.origin ?? .zero }
        set { view?.bounds.origin = newValue }
    }
    
    /// The insets applied to the content of the view.
    var contentInset: UIEdgeInsets {
        (view as? UIScrollView)?.adjustedContentInset ?? .zero
    }
    
    /// The bounds of the view.
    var bounds: CGRect {
        view?.bounds ?? .zero
    }

    var visibleFrame: CGRect {
        (contentView?.convert(bounds, from: view) ?? bounds).inset(by: visibleFrameInsets)
    }

    /// The size of the view adjusted for the content inset.
    var adjustedSize: CGSize {
        bounds.size.inset(by: contentInset)
    }
    
    /// The scale at which the content of the view is zoomed.
    var zoomScale: CGFloat {
        (view as? UIScrollView)?.zoomScale ?? 1
    }

    /// Initializes a new `ComponentEngine` with the given view.
    /// - Parameter view: The `UIView` to be managed by the engine.
    init(view: UIView) {
        self.view = view
    }

    /// Lays out the subview, reloading data if necessary or rendering if bounds have changed.
    func layoutSubview() {
        if needsReload || shouldReloadForSizeChange {
            reloadData()
        } else if bounds != lastRenderBounds || needsRender {
            render(shouldUpdateViews: false)
        }
        contentView?.frame = CGRect(origin: .zero, size: contentSize)
        ensureZoomViewIsCentered()
    }

    private var shouldReloadForSizeChange: Bool {
        let currentSize = bounds.size
        let lastSize = lastRenderBounds.size
        return (reloadOnSizeChangeAxes.contains(.x) && currentSize.width != lastSize.width)
            || (reloadOnSizeChangeAxes.contains(.y) && currentSize.height != lastSize.height)
    }

    /// Marks the view as needing a reload (layout + render) and schedules an update.
    public func setNeedsReload() {
        needsReload = true
        view?.setNeedsLayout()
    }

    /// Marks the view as needing a render (no layout) and schedules an update.
    /// A renderNode must be present
    public func setNeedsRender() {
        needsRender = true
        view?.setNeedsLayout()
    }

    /// Reloads the view, rendering the component.
    /// - Parameter contentOffsetAdjustFn: An optional closure that adjusts the content offset after the layout is finished, but berfore any view is rendered.
    public func reloadData(contentOffsetAdjustFn: (() -> CGPoint)? = nil) {
        guard !isReloading, allowReload else { return }
        let contentOffsetAdjustFn = contentOffsetAdjustFn ?? nextContentOffsetAdjustFn
        // Clear the current reload request up front so any setNeedsReload() calls
        // during render/layout are preserved for a follow-up pass.
        needsReload = false
        isReloading = true
        defer {
            nextContentOffsetAdjustFn = nil
            reloadCount += 1
            isReloading = false
            if let onFirstReload, let view, reloadCount == 1 {
                onFirstReload(view)
            }
        }

        if renderOnly {
            adjustContentOffset(contentOffsetAdjustFn: contentOffsetAdjustFn)
            render(shouldUpdateViews: true)
        } else if asyncLayout {
            layoutComponentAsync(contentOffsetAdjustFn: contentOffsetAdjustFn)
        } else {
            layoutComponent(contentOffsetAdjustFn: contentOffsetAdjustFn)
        }
    }

    private var asyncLayoutID: UUID?
    private func layoutComponentAsync(contentOffsetAdjustFn: (() -> CGPoint)?) {
        guard let view, let component else { return }

        let adjustedSize = adjustedSize
        let asyncLayoutID = UUID()
        self.asyncLayoutID = asyncLayoutID
        Self.asyncLayoutQueue.async { [weak self] in
            let renderNode = EnvironmentValues.with(values: .init(\.hostingView, value: view)) {
                component.layout(Constraint(maxSize: adjustedSize))
            }
            DispatchQueue.main.async {
                guard let self, self.asyncLayoutID == asyncLayoutID else { return }
                self.didFinishLayout(renderNode: renderNode, contentOffsetAdjustFn: contentOffsetAdjustFn)
            }
        }
    }

    private func layoutComponent(contentOffsetAdjustFn: (() -> CGPoint)?) {
        guard let view, let component else { return }

        let renderNode = EnvironmentValues.with(values: .init(\.hostingView, value: view)) {
            component.layout(Constraint(maxSize: adjustedSize))
        }
        
        didFinishLayout(renderNode: renderNode, contentOffsetAdjustFn: contentOffsetAdjustFn)
    }

    private func didFinishLayout(renderNode: any RenderNode, contentOffsetAdjustFn: (() -> CGPoint)?) {
        contentSize = renderNode.size * zoomScale
        self.renderNode = renderNode
        adjustContentOffset(contentOffsetAdjustFn: contentOffsetAdjustFn)
        render(shouldUpdateViews: true)
    }

    private func adjustContentOffset(contentOffsetAdjustFn: (() -> CGPoint)?) {
        let oldContentOffset = contentOffset
        if let offset = contentOffsetAdjustFn?() {
            contentOffset = offset
        }
        contentOffsetDelta = contentOffset - oldContentOffset
    }

    /// Renders the render node based on the visibleFrame, optionally updating views.
    /// - Parameters:
    ///   - shouldUpdateViews: A Boolean value that determines if the views should be updated.
    private func render(shouldUpdateViews: Bool) {
        guard let view, allowReload, !isRendering, let renderNode else { return }
        isRendering = true

        animator.willUpdate(hostingView: view)
        var newVisibleRenderables = renderNode._visibleRenderablesWithUniqueIDs(in: visibleFrame)
        // Some render nodes update size while collecting visible renderables.
        contentSize = renderNode.size * zoomScale
        if snapsToPixels {
            let pixelsPerPoint = pixelScale(of: view) * zoomScale
            for index in newVisibleRenderables.indices {
                newVisibleRenderables[index].frame = newVisibleRenderables[index].frame.snappedToPixels(scale: pixelsPerPoint)
            }
        }

        let newViews: [UIView] = if useLegacyRenderingMode {
            performLegacyRender(
                hostingView: view,
                newVisibleRenderables: newVisibleRenderables,
                shouldUpdateViews: shouldUpdateViews
            )
        } else {
            ComponentViewDiffApplier.apply(
                componentEngine: self,
                newRenderables: newVisibleRenderables,
                shouldUpdateViews: shouldUpdateViews
            )
        }

        visibleRenderables = newVisibleRenderables
        visibleViews = newViews
        lastRenderBounds = bounds
        needsRender = false
        isRendering = false
    }

    /// The number of pixels in a point where `view` is shown.
    private func pixelScale(of view: UIView) -> CGFloat {
        if let window = view.window {
            return window.screen.scale
        }
        let traitScale = view.traitCollection.displayScale
        return traitScale > 0 ? traitScale : UIScreen.main.scale
    }

    // MARK: - Cached State

    internal var measuredSizes: [String: CGSize] = [:]

    /// Ensures that the zoom view is centered within the scroll view if it is smaller than the scroll view's bounds.
    public func ensureZoomViewIsCentered() {
        guard let contentView else { return }
        let boundsSize: CGRect
        boundsSize = bounds.inset(by: contentInset)
        var frameToCenter = contentView.frame

        if centerContentViewHorizontally, frameToCenter.size.width < boundsSize.width {
            frameToCenter.origin.x = (boundsSize.width - frameToCenter.size.width) * 0.5
        } else {
            frameToCenter.origin.x = 0
        }

        if centerContentViewVertically, frameToCenter.size.height < boundsSize.height {
            frameToCenter.origin.y = (boundsSize.height - frameToCenter.size.height) * 0.5
        } else {
            frameToCenter.origin.y = 0
        }

        contentView.frame = frameToCenter
    }

    /// Calculates the size that fits the current component within the given size.
    /// - Parameter size: The size within which the component should fit.
    /// - Returns: The size that fits the component.
    public func sizeThatFits(_ size: CGSize) -> CGSize {
        component?.layout(Constraint(maxSize: size)).size ?? .zero
    }

    /// Replaces a cell's identifier with a new identifier.
    ///
    /// This is used to replace a cell's identifier with a new identifer
    /// Useful when a cell's identifier is going to change with the next
    /// reloadData, but you want to keep the same cell view.
    /// - Parameters:
    ///   - identifier: The current identifier of the cell.
    ///   - newIdentifier: The new identifier to replace the current identifier.
    public func replace(identifier: String, with newIdentifier: String) {
        for (i, renderable) in visibleRenderables.enumerated() where renderable.id == identifier {
            visibleRenderables[i].id = newIdentifier
            break
        }
    }

    /// Reloads the component with an existing render node, skipping reload.
    /// This is a performance hack that skips layout for the component if it has already been layed out.
    /// - Parameters:
    ///   - component: The component to be reloaded.
    ///   - renderNode: The existing render node to use for the reload.
    public func reloadWithExisting(component: any Component, renderNode: any RenderNode) {
        self.component = component
        self.renderNode = renderNode
        self.renderOnly = true
    }
}


/// Extension to provide additional functionalities to view lookup and frame calculation.
extension ComponentEngine {
    /// Returns the view at a given point if it exists within the visible views.
    public func view(at point: CGPoint) -> UIView? {
        guard let view else { return nil }
        return visibleViews.first {
            $0.point(inside: $0.convert(point, from: view), with: nil)
        }
    }

    /// Returns the frame associated with a given identifier if it exists within the render node.
    public func frame(id: String) -> CGRect? {
        renderNode?.frame(id: id)
    }

    /// Returns the visible view associated with a given identifier if it exists within the visible renderables.
    public func visibleView(id: String) -> UIView? {
        for (view, renderable) in zip(visibleViews, visibleRenderables) {
            if renderable.id == id {
                return view
            }
        }
        return nil
    }

    @discardableResult public func scrollTo(id: String, animated: Bool) -> Bool {
        if let frame = renderNode?.frame(id: id), let view = view as? UIScrollView {
            view.scrollRectToVisible(frame, animated: animated)
            return true
        } else {
            return false
        }
    }
}

extension CGRect {
    /// This frame with its origin on the nearest pixel and its size rounded up to whole pixels.
    /// - Parameter scale: Pixels per point.
    func snappedToPixels(scale: CGFloat) -> CGRect {
        guard scale > 0, origin.x.isFinite, origin.y.isFinite, size.width.isFinite, size.height.isFinite else {
            return self
        }
        // A size a hair over a whole pixel, from floating point, stays at that pixel rather than taking another.
        let tolerance: CGFloat = 0.001
        func roundedUp(_ length: CGFloat) -> CGFloat {
            (length * scale - tolerance).rounded(.up) / scale
        }
        return CGRect(
            x: (origin.x * scale).rounded() / scale,
            y: (origin.y * scale).rounded() / scale,
            width: roundedUp(size.width),
            height: roundedUp(size.height)
        )
    }
}
