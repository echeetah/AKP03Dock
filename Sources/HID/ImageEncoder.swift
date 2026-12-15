// <module id="HID.ImageEncoder" version="1.0.0" domain="DOM-HID" layer="LAY-IO">
//   <purpose>JPEG encoding, rotation and resizing of key images and the boot logo for upload.</purpose>
//   <context>Aspect-fill is the one scaling policy for stills and GIF frames, so a pressed GIF does not jump geometry.</context>
//   <map>
//     <symbol name="ImageEncoderError">Errors that can occur during image encoding and processing</symbol>
//     <symbol name="ImageEncoder">A utility struct for processing and encoding images for the AKP03 device family</symbol>
//     <symbol name="ImageEncoder.resizeImage">Resizes a `CGImage` to the specified dimensions</symbol>
//     <symbol name="ImageEncoder.resizeImageAspectFill">Scales the image to cover the target size **without distorting it**, cropping whatever</symbol>
//     <symbol name="ImageEncoder.rotateImage90DegreesClockwise">Rotates a `CGImage` by 90 degrees clockwise</symbol>
//     <symbol name="ImageEncoder.encodeToJPEG">Encodes a `CGImage` to JPEG format</symbol>
//     <symbol name="ImageEncoder.encodeButtonImage">Processes and encodes an image for a device button based on the model's specifications</symbol>
//     <symbol name="ImageEncoder.encodeBootLogo">Processes and encodes a boot logo image</symbol>
//     <symbol name="ImageEncoder.createTestImage">Creates a solid-color test image</symbol>
//     <symbol name="ImageEncoder.createTextImage">Creates an image with text centered on a solid background</symbol>
//     <symbol name="ImageEncoder.createInsetSquareImage">Diagnostic helper: draws a fixed-size canvas with one solid background color and a</symbol>
//     <symbol name="ImageEncoder.createAlignmentTestImage">Diagnostic helper: a calibration target that makes orientation and centering readable</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

//
//  ImageEncoder.swift
//  AKP03Dock
//

import CoreGraphics
import CoreText
import ImageIO
import Foundation
import UniformTypeIdentifiers

/// Errors that can occur during image encoding and processing.
public enum ImageEncoderError: Error {
    case contextCreationFailed
    case imageProcessingFailed
    case encodingFailed
    case dataAllocationFailed
}

/// A utility struct for processing and encoding images for the AKP03 device family.
public struct ImageEncoder {
    
    /// Resizes a `CGImage` to the specified dimensions.
    ///
    /// **Stretches** the image to exactly the given dimensions, ignoring its aspect ratio.
    /// For a non-square source drawn into a square key cell this visibly distorts it — use
    /// `resizeImageAspectFill` unless the distortion is what you want (e.g. the boot logo,
    /// which is authored at the panel's own 240x320 aspect).
    ///
    /// - Parameters:
    ///   - image: The source image.
    ///   - width: The target width in pixels.
    ///   - height: The target height in pixels.
    /// - Returns: A resized `CGImage`.
    /// - Throws: `ImageEncoderError` if processing fails.
    public static func resizeImage(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw ImageEncoderError.contextCreationFailed
        }
        
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo) else {
            throw ImageEncoderError.contextCreationFailed
        }
        
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        
        guard let resizedImage = context.makeImage() else {
            throw ImageEncoderError.imageProcessingFailed
        }
        
        return resizedImage
    }
    
    /// Scales the image to cover the target size **without distorting it**, cropping whatever
    /// overflows — the same policy `ImageRenderer` uses for still images.
    ///
    /// The two must agree. They didn't: GIF frames went through the stretching `resizeImage`
    /// while the press animation rendered the same GIF through `ImageRenderer`'s aspect fill,
    /// so pressing a GIF button made the picture visibly snap to a different geometry and back.
    ///
    /// - Parameters:
    ///   - image: The source image.
    ///   - width: The target width in pixels.
    ///   - height: The target height in pixels.
    /// - Returns: A resized `CGImage` of exactly the requested size.
    /// - Throws: `ImageEncoderError` if processing fails.
    public static func resizeImageAspectFill(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw ImageEncoderError.contextCreationFailed
        }
        guard image.width > 0, image.height > 0 else {
            throw ImageEncoderError.imageProcessingFailed
        }
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width * 4,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ImageEncoderError.contextCreationFailed
        }

        // Scale by whichever axis needs the most magnification, so the target is fully
        // covered, then centre the overflow so it is cropped evenly on both sides.
        let scale = max(CGFloat(width) / CGFloat(image.width),
                        CGFloat(height) / CGFloat(image.height))
        let drawWidth = CGFloat(image.width) * scale
        let drawHeight = CGFloat(image.height) * scale

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (CGFloat(width) - drawWidth) / 2,
                                       y: (CGFloat(height) - drawHeight) / 2,
                                       width: drawWidth,
                                       height: drawHeight))

        guard let resized = context.makeImage() else {
            throw ImageEncoderError.imageProcessingFailed
        }
        return resized
    }

    /// Rotates a `CGImage` by 90 degrees clockwise.
    ///
    /// - Parameter image: The source image.
    /// - Returns: A rotated `CGImage`.
    /// - Throws: `ImageEncoderError` if processing fails.
    public static func rotateImage90DegreesClockwise(_ image: CGImage) throws -> CGImage {
        let originalWidth = image.width
        let originalHeight = image.height
        
        // After 90 degrees rotation, width and height are swapped
        let newWidth = originalHeight
        let newHeight = originalWidth
        
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw ImageEncoderError.contextCreationFailed
        }
        
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil,
                                      width: newWidth,
                                      height: newHeight,
                                      bitsPerComponent: 8,
                                      bytesPerRow: newWidth * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo) else {
            throw ImageEncoderError.contextCreationFailed
        }
        
        // A 90° rotation is a pure pixel remap — no resampling is mathematically required.
        // Left on, CoreGraphics' default interpolation/antialiasing can still smear the
        // result by a subpixel, which on a 60x60 icon shows up as edge lines looking a
        // pixel thicker on two sides than the other two. Force an exact copy instead.
        context.interpolationQuality = .none
        context.setShouldAntialias(false)

        // Core Graphics origin is bottom-left
        // To rotate 90° clockwise, we rotate by -pi/2
        context.translateBy(x: CGFloat(newWidth) / 2, y: CGFloat(newHeight) / 2)
        context.rotate(by: -.pi / 2)
        context.translateBy(x: -CGFloat(originalWidth) / 2, y: -CGFloat(originalHeight) / 2)

        context.draw(image, in: CGRect(x: 0, y: 0, width: originalWidth, height: originalHeight))
        
        guard let rotatedImage = context.makeImage() else {
            throw ImageEncoderError.imageProcessingFailed
        }
        
        return rotatedImage
    }
    
    /// Encodes a `CGImage` to JPEG format.
    ///
    /// - Parameters:
    ///   - image: The source image.
    ///   - quality: The JPEG compression quality (0.0 to 1.0). Default is 0.9.
    /// - Returns: The encoded JPEG data.
    /// - Throws: `ImageEncoderError` if encoding fails.
    public static func encodeToJPEG(_ image: CGImage, quality: CGFloat = 0.9) throws -> Data {
        let mutableData = NSMutableData()
        // Use "public.jpeg" UTType identifier
        guard let destination = CGImageDestinationCreateWithData(mutableData, "public.jpeg" as CFString, 1, nil) else {
            throw ImageEncoderError.dataAllocationFailed
        }
        
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        
        guard CGImageDestinationFinalize(destination) else {
            throw ImageEncoderError.encodingFailed
        }
        
        return mutableData as Data
    }
    
    /// Processes and encodes an image for a device button based on the model's specifications.
    ///
    /// - Parameters:
    ///   - image: The source image.
    ///   - model: The device model determining resolution and rotation requirements.
    /// - Returns: The encoded JPEG data ready to be sent to the device.
    /// - Throws: `ImageEncoderError` if processing or encoding fails.
    public static func encodeButtonImage(image: CGImage, model: DeviceModel) throws -> Data {
        let size = model.buttonImageResolution
        var processedImage = try resizeImage(image, width: size, height: size)
        
        if model.requiresImageRotation {
            processedImage = try rotateImage90DegreesClockwise(processedImage)
        }
        
        return try encodeToJPEG(processedImage, quality: 0.9)
    }
    
    /// Processes and encodes a boot logo image.
    ///
    /// The image is resized to 240x320, rotated 90 degrees clockwise, and encoded as a JPEG.
    ///
    /// - Parameter image: The source image.
    /// - Returns: The encoded JPEG data for the boot logo.
    /// - Throws: `ImageEncoderError` if processing or encoding fails.
    public static func encodeBootLogo(image: CGImage) throws -> Data {
        // According to specs, boot logo is 240x320 and needs 90 degree clockwise rotation
        let processedImage = try resizeImage(image, width: 240, height: 320)
        let rotatedImage = try rotateImage90DegreesClockwise(processedImage)
        
        return try encodeToJPEG(rotatedImage, quality: 0.9)
    }
    
    /// Creates a solid-color test image.
    ///
    /// - Parameters:
    ///   - color: A tuple containing RGB values (0-255).
    ///   - size: The width and height of the square image.
    /// - Returns: A solid color `CGImage`.
    /// - Throws: `ImageEncoderError` if creation fails.
    public static func createTestImage(color: (r: UInt8, g: UInt8, b: UInt8), size: Int) throws -> CGImage {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw ImageEncoderError.contextCreationFailed
        }
        
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil,
                                      width: size,
                                      height: size,
                                      bitsPerComponent: 8,
                                      bytesPerRow: size * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo) else {
            throw ImageEncoderError.contextCreationFailed
        }
        
        let cgColor = CGColor(srgbRed: CGFloat(color.r) / 255.0,
                              green: CGFloat(color.g) / 255.0,
                              blue: CGFloat(color.b) / 255.0,
                              alpha: 1.0)
        
        context.setFillColor(cgColor)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        
        guard let image = context.makeImage() else {
            throw ImageEncoderError.imageProcessingFailed
        }
        
        return image
    }
    
    /// Creates an image with text centered on a solid background.
    ///
    /// - Parameters:
    ///   - text: The text to render.
    ///   - size: The width and height of the square image.
    ///   - backgroundColor: A tuple containing RGB values for the background.
    ///   - textColor: A tuple containing RGB values for the text.
    /// - Returns: A `CGImage` containing the text.
    /// - Throws: `ImageEncoderError` if creation fails.
    public static func createTextImage(text: String, size: Int, backgroundColor: (r: UInt8, g: UInt8, b: UInt8), textColor: (r: UInt8, g: UInt8, b: UInt8)) throws -> CGImage {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw ImageEncoderError.contextCreationFailed
        }
        
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil,
                                      width: size,
                                      height: size,
                                      bitsPerComponent: 8,
                                      bytesPerRow: size * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo) else {
            throw ImageEncoderError.contextCreationFailed
        }
        
        // Fill background
        let bgCGColor = CGColor(srgbRed: CGFloat(backgroundColor.r) / 255.0,
                                green: CGFloat(backgroundColor.g) / 255.0,
                                blue: CGFloat(backgroundColor.b) / 255.0,
                                alpha: 1.0)
        context.setFillColor(bgCGColor)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        
        // Draw text
        let textCGColor = CGColor(srgbRed: CGFloat(textColor.r) / 255.0,
                                  green: CGFloat(textColor.g) / 255.0,
                                  blue: CGFloat(textColor.b) / 255.0,
                                  alpha: 1.0)
        
        // Use CoreText for rendering
        let fontSize = CGFloat(size) * 0.3
        let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil) ?? CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        
        let attributes: [String: Any] = [
            kCTFontAttributeName as String: font,
            kCTForegroundColorAttributeName as String: textCGColor
        ]
        
        let cfAttributes = attributes as CFDictionary
        let cfString = text as CFString
        guard let attrString = CFAttributedStringCreate(kCFAllocatorDefault, cfString, cfAttributes) else {
            throw ImageEncoderError.imageProcessingFailed
        }
        let line = CTLineCreateWithAttributedString(attrString)
        let typographicBounds = CTLineGetBoundsWithOptions(line, [])
        
        // Calculate text bounds to center it
        let textWidth = typographicBounds.width
        let x = (CGFloat(size) - textWidth) / 2.0
        // Approximate vertical center taking font baseline into account
        let y = (CGFloat(size) - typographicBounds.height) / 2.0 - typographicBounds.minY
        
        context.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, context)
        
        guard let image = context.makeImage() else {
            throw ImageEncoderError.imageProcessingFailed
        }

        return image
    }

    /// Diagnostic helper: draws a fixed-size canvas with one solid background color and a
    /// smaller, differently-colored square (with a text label) anchored at the
    /// bottom-left corner (CGContext's native origin) rather than centered — this isolates
    /// the "how big before it clips" question from any centering/offset ambiguity. Push the
    /// same `canvasSize` to several buttons with different `squareSize`s; the largest
    /// `squareSize` that still shows a visible margin of `canvasColor` on the top/right
    /// (rather than the square reaching or exceeding the visible screen edge) tells you the
    /// real size.
    public static func createInsetSquareImage(
        canvasSize: Int,
        squareSize: Int,
        canvasColor: (r: UInt8, g: UInt8, b: UInt8),
        squareColor: (r: UInt8, g: UInt8, b: UInt8),
        text: String,
        textColor: (r: UInt8, g: UInt8, b: UInt8)
    ) throws -> CGImage {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw ImageEncoderError.contextCreationFailed
        }

        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil,
                                      width: canvasSize,
                                      height: canvasSize,
                                      bitsPerComponent: 8,
                                      bytesPerRow: canvasSize * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo) else {
            throw ImageEncoderError.contextCreationFailed
        }

        let canvasCGColor = CGColor(srgbRed: CGFloat(canvasColor.r) / 255.0,
                                    green: CGFloat(canvasColor.g) / 255.0,
                                    blue: CGFloat(canvasColor.b) / 255.0,
                                    alpha: 1.0)
        context.setFillColor(canvasCGColor)
        context.fill(CGRect(x: 0, y: 0, width: canvasSize, height: canvasSize))

        // Anchored at (0, 0) — CGContext's native origin is bottom-left — instead of centered.
        let squareRect = CGRect(x: 0, y: 0, width: CGFloat(squareSize), height: CGFloat(squareSize))
        let squareCGColor = CGColor(srgbRed: CGFloat(squareColor.r) / 255.0,
                                    green: CGFloat(squareColor.g) / 255.0,
                                    blue: CGFloat(squareColor.b) / 255.0,
                                    alpha: 1.0)
        context.setFillColor(squareCGColor)
        context.fill(squareRect)

        let textCGColor = CGColor(srgbRed: CGFloat(textColor.r) / 255.0,
                                  green: CGFloat(textColor.g) / 255.0,
                                  blue: CGFloat(textColor.b) / 255.0,
                                  alpha: 1.0)
        let fontSize = CGFloat(squareSize) * 0.3
        let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil) ?? CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let attributes: [String: Any] = [
            kCTFontAttributeName as String: font,
            kCTForegroundColorAttributeName as String: textCGColor
        ]
        guard let attrString = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attributes as CFDictionary) else {
            throw ImageEncoderError.imageProcessingFailed
        }
        let line = CTLineCreateWithAttributedString(attrString)
        let typographicBounds = CTLineGetBoundsWithOptions(line, [])
        let textX = squareRect.midX - typographicBounds.width / 2.0
        let textY = squareRect.midY - typographicBounds.height / 2.0 - typographicBounds.minY
        context.textPosition = CGPoint(x: textX, y: textY)
        CTLineDraw(line, context)

        guard let image = context.makeImage() else {
            throw ImageEncoderError.imageProcessingFailed
        }

        return image
    }

    /// Diagnostic helper: a calibration target that makes orientation and centering readable
    /// at a glance. Draws a 1px white frame around the full canvas, a distinctly colored
    /// marker in each corner, and a small cross at the exact center:
    ///
    ///   bottom-left = RED     bottom-right = GREEN
    ///   top-left    = BLUE    top-right    = YELLOW   (in source coordinates)
    ///
    /// On screen, which corner each color lands in reveals the applied rotation/mirroring;
    /// a frame that's clipped or inset on one side reveals an offset.
    public static func createAlignmentTestImage(size: Int) throws -> CGImage {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw ImageEncoderError.contextCreationFailed
        }

        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil,
                                      width: size,
                                      height: size,
                                      bitsPerComponent: 8,
                                      bytesPerRow: size * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo) else {
            throw ImageEncoderError.contextCreationFailed
        }

        let s = CGFloat(size)

        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: s, height: s))

        // Full-bleed 1px frame — any missing edge means the image is clipped or offset.
        context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.setLineWidth(1)
        context.stroke(CGRect(x: 0.5, y: 0.5, width: s - 1, height: s - 1))

        let m = max(6, s * 0.2) // corner marker size
        let corners: [(CGRect, CGColor)] = [
            (CGRect(x: 0, y: 0, width: m, height: m), CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)),          // bottom-left  RED
            (CGRect(x: s - m, y: 0, width: m, height: m), CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)),      // bottom-right GREEN
            (CGRect(x: 0, y: s - m, width: m, height: m), CGColor(srgbRed: 0.2, green: 0.4, blue: 1, alpha: 1)),  // top-left     BLUE
            (CGRect(x: s - m, y: s - m, width: m, height: m), CGColor(srgbRed: 1, green: 1, blue: 0, alpha: 1)),  // top-right    YELLOW
        ]
        for (rect, color) in corners {
            context.setFillColor(color)
            context.fill(rect)
        }

        // Center cross
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: s / 2 - 1, y: s / 2 - 8, width: 2, height: 16))
        context.fill(CGRect(x: s / 2 - 8, y: s / 2 - 1, width: 16, height: 2))

        guard let image = context.makeImage() else {
            throw ImageEncoderError.imageProcessingFailed
        }

        return image
    }
}

