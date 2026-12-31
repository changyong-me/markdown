import UIKit

/// A modal document has no previous controller for UIKit's interactive pop gesture.
final class EditorNavigationController: UINavigationController {
  private let editor: EditorViewController
  private var backSwipe: UIViewPropertyAnimator?

  init(editor: EditorViewController) {
    self.editor = editor
    super.init(rootViewController: editor)
    modalPresentationStyle = .overFullScreen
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
    guard let view = edge.view, topViewController === editor, presentedViewController == nil else {
      cancelSwipe()
      return
    }
    let direction: CGFloat = edge.edges == .left ? 1 : -1
    let distance = edge.translation(in: view.window).x * direction
    let width = view.bounds.width
    switch edge.state {
    case .began:
      let animator = UIViewPropertyAnimator(duration: 0.28, curve: .easeOut) {
        view.transform = CGAffineTransform(translationX: width * direction, y: 0)
      }
      animator.pauseAnimation()
      backSwipe = animator
    case .changed:
      backSwipe?.fractionComplete = min(1, max(0, distance / width))
    case .ended:
      let projected = distance + edge.velocity(in: view.window).x * direction * 0.15
      if projected >= width * 0.45 {
        editor.requestClose()
      } else {
        cancelSwipe()
      }
    case .cancelled, .failed:
      cancelSwipe()
    default: break
    }
  }

  func cancelSwipe() {
    guard let swipe = backSwipe else { return }
    backSwipe = nil
    swipe.isReversed = true
    swipe.continueAnimation(withTimingParameters: nil, durationFactor: 0)
  }

  // Keep the preview reversible until the document has actually closed.
  func finishSwipe() async -> Bool {
    guard let swipe = backSwipe else { return false }
    backSwipe = nil
    await withCheckedContinuation { continuation in
      swipe.addCompletion { _ in continuation.resume() }
      swipe.continueAnimation(withTimingParameters: nil, durationFactor: 0)
    }
    return true
  }
}
