import UIKit

/// A modal document has no previous controller for UIKit's interactive pop gesture.
final class EditorNavigationController: UINavigationController {
  private let dismissal = BackSwipe()

  init(editor: EditorViewController) {
    super.init(rootViewController: editor)
    modalPresentationStyle = .fullScreen
    transitioningDelegate = dismissal
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(swipeBack(_:)))
    edge.edges = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .right : .left
    view.addGestureRecognizer(edge)
  }

  @objc private func swipeBack(_ edge: UIScreenEdgePanGestureRecognizer) {
    dismissal.handle(edge, in: self)
  }

  func completeSwipe(documentClosed: Bool) async -> Bool {
    await dismissal.completeSwipe(documentClosed: documentClosed)
  }
}

private final class BackSwipe: NSObject, UIViewControllerTransitioningDelegate,
  UIViewControllerAnimatedTransitioning
{
  private enum Swipe {
    case dragging(UIPercentDrivenInteractiveTransition)
    case cancelling
    case completing(CheckedContinuation<Bool, Never>)
  }

  private var swipe: Swipe?

  func handle(_ edge: UIScreenEdgePanGestureRecognizer, in navigation: UINavigationController) {
    guard let editor = navigation.topViewController as? EditorViewController else { return }
    if edge.state == .began {
      guard navigation.presentedViewController == nil,
        navigation.transitionCoordinator == nil, swipe == nil
      else { return }
      swipe = .dragging(UIPercentDrivenInteractiveTransition())
      navigation.dismiss(animated: true)
      return
    }

    guard case .dragging(let interaction) = swipe, let view = edge.view else { return }
    let direction: CGFloat = edge.edges == .left ? 1 : -1
    let distance = edge.translation(in: view.window).x * direction
    let width = view.bounds.width
    switch edge.state {
    case .changed:
      interaction.update(min(1, max(0, distance / width)))
    case .ended:
      let projected = distance + edge.velocity(in: view.window).x * direction * 0.15
      if projected >= width * 0.45 {
        editor.requestClose()
        return
      }
      fallthrough
    case .cancelled, .failed:
      swipe = .cancelling
      interaction.cancel()
    default: break
    }
  }

  // An incoming Files request may also close the document while a short swipe is reversing.
  func completeSwipe(documentClosed: Bool) async -> Bool {
    guard let swipe else { return false }
    return await withCheckedContinuation { continuation in
      self.swipe = .completing(continuation)
      guard case .dragging(let interaction) = swipe else { return }
      if documentClosed {
        interaction.finish()
      } else {
        interaction.cancel()
      }
    }
  }

  func animationController(forDismissed dismissed: UIViewController)
    -> UIViewControllerAnimatedTransitioning?
  {
    swipe == nil ? nil : self
  }

  func interactionControllerForDismissal(using animator: UIViewControllerAnimatedTransitioning)
    -> UIViewControllerInteractiveTransitioning?
  {
    guard case .dragging(let interaction) = swipe else { return nil }
    return interaction
  }

  func transitionDuration(using context: UIViewControllerContextTransitioning?) -> TimeInterval {
    0.28
  }

  func animateTransition(using context: UIViewControllerContextTransitioning) {
    guard let source = context.view(forKey: .from) else {
      context.completeTransition(false)
      return
    }
    if let target = context.view(forKey: .to), let presenter = context.viewController(forKey: .to) {
      target.frame = context.finalFrame(for: presenter)
      context.containerView.insertSubview(target, belowSubview: source)
    }
    let frame = source.frame
    let offset =
      source.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -frame.width : frame.width
    let duration = transitionDuration(using: context)
    UIView.animate(withDuration: duration, delay: 0, options: .curveLinear) {
      source.frame = frame.offsetBy(dx: offset, dy: 0)
    } completion: { _ in
      if context.transitionWasCancelled { source.frame = frame }
      context.completeTransition(!context.transitionWasCancelled)
    }
  }

  func animationEnded(_ transitionCompleted: Bool) {
    if case .completing(let continuation) = swipe {
      continuation.resume(returning: transitionCompleted)
    }
    swipe = nil
  }
}
