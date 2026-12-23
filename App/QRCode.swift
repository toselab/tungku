import CoreImage.CIFilterBuiltins
import SwiftUI

struct QRCode: View {
  let text: String

  private var image: CGImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
  }

  var body: some View {
    if let image {
      Image(decorative: image, scale: 1)
        .interpolation(.none)
        .resizable()
        .frame(width: 120, height: 120)
        .padding(6)
        .background(.white, in: .rect(cornerRadius: 6))
        .accessibilityElement()
        .accessibilityLabel("QR code of \(text)")
        .help(text)
    }
  }
}
