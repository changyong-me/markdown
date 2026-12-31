import UIKit

final class LaunchHeader: UIView {
  private let page = UIImageView(image: UIImage(resource: .launchPage))

  private var caption: UILabel?

  static func configure(_ options: UIDocumentViewController.LaunchOptions) {
    let artwork = LaunchHeader()
    let subtitle = "마크다운 문서를 열고 편집하세요."
    if #available(iOS 27.0, *) {
      options.subtitle = subtitle
    } else {
      // iOS 26 has no launch subtitle. Use the space below the primary action.
      let caption = UILabel()
      caption.text = subtitle
      caption.textColor = .secondaryLabel
      caption.font = .preferredFont(forTextStyle: .subheadline)
      caption.adjustsFontForContentSizeCategory = true
      caption.adjustsFontSizeToFitWidth = true
      caption.textAlignment = .center
      artwork.addSubview(caption)
      artwork.caption = caption
    }
    options.backgroundAccessoryView = artwork
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    page.layer.shadowColor = UIColor.systemBlue.cgColor
    page.layer.shadowOffset = CGSize(width: 0, height: 6)
    page.layer.shadowOpacity = 0.23
    page.layer.shadowRadius = 8
    page.transform = CGAffineTransform(rotationAngle: .pi / 25)
    addSubview(page)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func layoutSubviews() {
    super.layoutSubviews()
    let compact = traitCollection.verticalSizeClass == .compact
    caption?.isHidden = compact
    caption?.frame = CGRect(x: 20, y: bounds.height * 0.38, width: bounds.width - 40, height: 36)

    // Reserve space for the system title and its margins before scaling the artwork.
    let width = min(88, max(0, bounds.width - 312))
    page.isHidden =
      width < 50 || compact
      || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
    page.bounds.size = CGSize(width: width, height: width * 108 / 88)
    page.center = CGPoint(x: bounds.width - 24 - width / 2, y: bounds.height * 0.23)
  }
}
