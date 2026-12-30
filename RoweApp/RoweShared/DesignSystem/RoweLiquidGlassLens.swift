#if os(macOS)
import AppKit
import ObjectiveC
import QuartzCore
import RoweCore
import SwiftUI

// MARK: - 1. Private macOS 26 Core Animation Liquid Glass Runtime Bridge

@MainActor
final class RoweLensRuntime {
    static let shared: RoweLensRuntime? = {
        guard #available(macOS 26.0, *) else {
            return nil
        }
        return RoweLensRuntime()
    }()

    private let layerTypes: [String: CALayer.Type]
    private let effectTypes: [String: NSObject.Type]
    private let filterClass: NSObjectProtocol
    private let filterSelector = NSSelectorFromString("filterWithName:")

    private init?() {
        let layers = ["CABackdropLayer", "CAPortalLayer", "CASDFLayer", "CASDFElementLayer"]
        let effects = ["CASDFOutputEffect", "CASDFGlassDisplacementEffect", "CASDFKeyFillHighlightEffect"]
        var layerTypes: [String: CALayer.Type] = [:]
        var effectTypes: [String: NSObject.Type] = [:]
        for name in layers {
            guard let type = NSClassFromString(name) as? CALayer.Type else {
                return nil
            }
            layerTypes[name] = type
        }
        for name in effects {
            guard let type = NSClassFromString(name) as? NSObject.Type else {
                return nil
            }
            effectTypes[name] = type
        }
        guard let filterType = NSClassFromString("CAFilter"),
              let filterClass = filterType as AnyObject as? NSObjectProtocol,
              let factory = class_getClassMethod(filterType, filterSelector),
              Self.matches(factory, result: "@", arguments: ["@"]),
              Self.supports(filterType, setters: ["name": "@"]),
              Self.supports(layerTypes["CABackdropLayer"]!, setters: ["scale": "d"]),
              Self.supports(layerTypes["CAPortalLayer"]!, setters: ["sourceLayer": "@", "hidesSourceLayer": "B", "matchesPosition": "B", "matchesTransform": "B"]),
              Self.supports(layerTypes["CASDFLayer"]!, setters: ["effect": "@", "smoothness": "d"]),
              Self.supports(layerTypes["CASDFElementLayer"]!, setters: ["mode": "@", "operation": "@"]),
              Self.supports(effectTypes["CASDFOutputEffect"]!, setters: ["minimum": "d", "maximum": "d"]),
              Self.supports(effectTypes["CASDFGlassDisplacementEffect"]!, setters: ["height": "d", "curvature": "d", "angle": "d", "maskOffset": "d"]),
              Self.supports(effectTypes["CASDFKeyFillHighlightEffect"]!, setters: [
                "keyColor": "^{CGColor", "fillColor": "^{CGColor", "keyHeight": "d", "fillHeight": "d",
                "keyAngle": "d", "fillAngle": "d", "keySpread": "d", "fillSpread": "d",
                "keyAmount": "d", "fillAmount": "d", "curvature": "d",
              ]) else {
            return nil
        }
        self.layerTypes = layerTypes
        self.effectTypes = effectTypes
        self.filterClass = filterClass
        guard makeFilter("glassBackground", inputs: RoweLensSurface.requiredBackgroundInputs) != nil,
              makeFilter("glassForeground", inputs: RoweLensSurface.foregroundInputs) != nil,
              makeFilter("gaussianBlur", inputs: ["inputRadius", "inputNormalizeEdges"]) != nil,
              makeFilter("colorMatrix", inputs: ["inputColorMatrix", "inputPremultipliedValues"]) != nil,
              makeFilter("vibrantColorMatrix", inputs: ["inputColorMatrix", "inputClamp"]) != nil,
              makeFilter("displacementMap", inputs: ["inputAmount", "inputSourceSublayerName"]) != nil else {
            return nil
        }
    }

    static func hasSetter(_ object: NSObject, key: String) -> Bool {
        object.responds(to: NSSelectorFromString("set" + key.prefix(1).uppercased() + key.dropFirst() + ":"))
    }

    private static func supports(_ type: AnyClass, setters: [String: String]) -> Bool {
        for (key, argument) in setters {
            let selector = NSSelectorFromString("set" + key.prefix(1).uppercased() + key.dropFirst() + ":")
            guard let method = class_getInstanceMethod(type, selector),
                  matches(method, result: "v", arguments: [argument]) else {
                return false
            }
        }
        return true
    }

    private static func matches(_ method: Method, result: String, arguments: [String]) -> Bool {
        guard method_getNumberOfArguments(method) == arguments.count + 2 else {
            return false
        }
        let returnType = method_copyReturnType(method)
        defer { free(returnType) }
        guard String(cString: returnType).hasPrefix(result) else {
            return false
        }
        for (index, expected) in arguments.enumerated() {
            guard let argument = method_copyArgumentType(method, UInt32(index + 2)) else {
                return false
            }
            let actual = String(cString: argument)
            free(argument)
            guard actual.hasPrefix(expected) else {
                return false
            }
        }
        return true
    }

    func layer(_ name: String) -> CALayer {
        let layer = layerTypes[name]!.init()
        layer.anchorPoint = .zero
        layer.masksToBounds = false
        return layer
    }

    func effect(_ name: String) -> NSObject {
        effectTypes[name]!.init()
    }

    func makeFilter(_ name: String, inputs: Set<String>) -> NSObject? {
        guard let filter = filterClass.perform(filterSelector, with: name)?.takeUnretainedValue() as? NSObject,
              filter.responds(to: NSSelectorFromString("inputKeys")),
              let keys = filter.value(forKey: "inputKeys") as? [String],
              inputs.isSubset(of: Set(keys)) else {
            return nil
        }
        return filter
    }

    func shape(size: CGSize, radius: CGFloat, effect: NSObject, name: String) -> CALayer {
        let field = layer("CASDFLayer")
        field.name = name
        field.frame = CGRect(origin: .zero, size: size)
        field.setValue(effect, forKey: "effect")
        field.setValue(0.0, forKey: "smoothness")
        let element = layer("CASDFElementLayer")
        element.frame = field.bounds
        element.cornerRadius = radius
        element.setValue("bounds", forKey: "mode")
        element.setValue("union", forKey: "operation")
        field.addSublayer(element)
        return field
    }
}

// MARK: - 2. Content Source & Spring Animation

@MainActor
struct RoweLensContentSourceInput {
    let view: NSView
    let lensedTintColor: NSColor?
    let unlensedTintColor: NSColor?
    let lensedScale: CGFloat
    let magnificationCenter: CGPoint?

    init(
        view: NSView,
        lensedTintColor: NSColor? = nil,
        unlensedTintColor: NSColor? = nil,
        lensedScale: CGFloat = 1,
        magnificationCenter: CGPoint? = nil
    ) {
        self.view = view
        self.lensedTintColor = lensedTintColor
        self.unlensedTintColor = unlensedTintColor
        self.lensedScale = lensedScale.isFinite ? max(0, lensedScale) : 1
        self.magnificationCenter = magnificationCenter.flatMap { $0.x.isFinite && $0.y.isFinite ? $0 : nil }
    }
}

@MainActor
struct RoweLensContentSource {
    let layer: CALayer
    let frame: CGRect
    let bounds: CGRect
    let magnificationCenter: CGPoint
    let lensedTintColor: NSColor?
    let unlensedTintColor: NSColor?
    let lensedScale: CGFloat
}

@MainActor
enum RoweLensAnimation {
    case immediate
    case animated(duration: TimeInterval, timingFunction: CAMediaTimingFunctionName)
    case spring(duration: TimeInterval)

    var duration: TimeInterval {
        switch self {
        case .immediate:
            return 0
        case let .animated(duration, _), let .spring(duration):
            return max(0, duration)
        }
    }

    func update(_ layer: CALayer, key: String, value: Any) {
        if let current = layer.value(forKeyPath: key) as? NSObject,
           let next = value as? NSObject,
           current.isEqual(next) {
            if case .immediate = self {
                layer.removeAnimation(forKey: key)
            }
            return
        }
        let existing = layer.animation(forKey: key) as? CABasicAnimation
        let previous = existing.map { layer.presentation()?.value(forKeyPath: key) ?? $0.fromValue } ?? layer.value(forKeyPath: key)
        layer.setValue(value, forKeyPath: key)
        layer.removeAnimation(forKey: key)
        guard duration > 0, let previous else {
            return
        }
        let animation: CABasicAnimation
        switch self {
        case .immediate:
            return
        case let .animated(duration, timingFunction):
            animation = CABasicAnimation(keyPath: key)
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: timingFunction)
        case let .spring(duration):
            let spring = CASpringAnimation(keyPath: key)
            spring.mass = 3
            spring.stiffness = 1000
            spring.damping = 500
            spring.duration = 0.5
            spring.speed = Float(0.5 / duration)
            spring.timingFunction = CAMediaTimingFunction(name: .linear)
            animation = spring
        }
        animation.fromValue = previous
        animation.toValue = value
        layer.add(animation, forKey: key)
    }

    func frame(_ layer: CALayer, _ frame: CGRect, boundsOrigin: CGPoint = .zero) {
        update(layer, key: "position", value: NSValue(point: frame.origin))
        update(layer, key: "bounds", value: NSValue(rect: CGRect(origin: boundsOrigin, size: frame.size)))
    }
}

// MARK: - 3. Portal Layer & Resting Frosted Pill

@MainActor
final class RoweLensPortal {
    let layer: CALayer
    private let runtime: RoweLensRuntime
    private var tintColor: NSColor?

    init(source: CALayer, runtime: RoweLensRuntime) {
        self.runtime = runtime
        layer = runtime.layer("CAPortalLayer")
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.setValue(source, forKey: "sourceLayer")
        layer.setValue(true, forKey: "hidesSourceLayer")
        layer.setValue(false, forKey: "matchesPosition")
        layer.setValue(false, forKey: "matchesTransform")
    }

    func updateTint(_ color: NSColor?) {
        guard tintColor != color else { return }
        tintColor = color
        guard let color = color?.usingColorSpace(.sRGB),
              let filter = runtime.makeFilter("colorMatrix", inputs: ["inputColorMatrix", "inputPremultipliedValues"]) else {
            layer.filters = nil
            return
        }
        let alpha = Float(color.alphaComponent)
        let matrix: [Float] = [
            0, 0, 0, Float(color.redComponent) * alpha, 0,
            0, 0, 0, Float(color.greenComponent) * alpha, 0,
            0, 0, 0, Float(color.blueComponent) * alpha, 0,
            0, 0, 0, alpha, 0,
        ]
        let value = matrix.withUnsafeBufferPointer {
            NSValue(bytes: $0.baseAddress!, objCType: "{CAColorMatrix=ffffffffffffffffffff}")
        }
        filter.setValue(value, forKey: "inputColorMatrix")
        filter.setValue(true, forKey: "inputPremultipliedValues")
        layer.filters = [filter]
    }

    func remove() {
        layer.setValue(nil, forKey: "sourceLayer")
        layer.removeFromSuperlayer()
    }
}

@MainActor
final class RoweLensRestingBackdrop {
    let layer = CALayer()
    private let backdrop: CALayer
    private let tint = CALayer()

    init?(runtime: RoweLensRuntime) {
        guard let blur = runtime.makeFilter("gaussianBlur", inputs: ["inputRadius", "inputNormalizeEdges"]) else {
            return nil
        }
        blur.setValue("lensRestingBlur", forKey: "name")
        blur.setValue(true, forKey: "inputNormalizeEdges")
        backdrop = runtime.layer("CABackdropLayer")
        backdrop.filters = [blur]
        layer.name = "lensRestingBackground"
        layer.anchorPoint = .zero
        layer.masksToBounds = true
        tint.anchorPoint = .zero
        layer.addSublayer(backdrop)
        layer.addSublayer(tint)
    }

    func update(frame: CGRect, opacity: CGFloat, blurRadius: CGFloat, tintColor: NSColor?, scale: CGFloat, animation: RoweLensAnimation) {
        let bounds = CGRect(origin: .zero, size: frame.size)
        animation.frame(layer, frame)
        animation.update(layer, key: "cornerRadius", value: frame.height / 2)
        animation.update(layer, key: "opacity", value: Float(opacity))
        for child in [backdrop, tint] {
            animation.frame(child, bounds)
            child.contentsScale = scale
        }
        layer.contentsScale = scale
        backdrop.setValue(scale, forKey: "scale")
        backdrop.setValue(blurRadius, forKeyPath: "filters.lensRestingBlur.inputRadius")
        tint.backgroundColor = tintColor?.cgColor
    }

    func remove() {
        layer.removeAllAnimations()
        layer.removeFromSuperlayer()
    }
}

// MARK: - 4. Refracting Liquid Glass Lens Surface

@MainActor
final class RoweLensSurface {
    static let renderOutset: CGFloat = 32

    static let backgroundInputs: Set<String> = [
        "inputSourceSublayerName", "inputInnerRefractionAmount", "inputInnerRefractionHeight",
        "inputOuterRefractionAmount", "inputOuterRefractionHeight", "inputRefractionOpacity",
        "inputBlurRadius", "inputBlurOpacity0", "inputBlurOpacity1", "inputBlurOpacity2", "inputBlurOpacity3",
        "inputFaceOpacity", "inputFaceColorMatrixWhite", "inputFaceColorMatrixBlack", "inputFaceColorMatrixSaturation",
        "inputFaceColorMatrixFillColor", "inputFaceColorMatrixMaxLuma", "inputFaceColorMatrixMaxLumaSDR",
        "inputBleedOpacity", "inputShadowOffset", "inputShadowAmount", "inputShadowHeight", "inputShadowOpacity",
        "inputShadowColorMatrixFillColor", "inputShadowRadius", "inputRingShadowOffset", "inputRingShadowStrokeWidth",
        "inputRingShadowBlurRadius", "inputRingShadowOpacity", "inputKeyFillHighlightHeight", "inputKeyFillHighlightAngle",
        "inputKeyFillHighlightSpread", "inputKeyFillHighlightSpreadSDR", "inputKeyFillHighlightAmount",
        "inputKeyFillHighlightEffectOffset", "inputKeyFillHighlightColorBias",
        "inputBlurFillLightenOpacity", "inputBlurFillDarkenOpacity", "inputBlurFillNormalOpacity",
    ]
    static let tuningBackgroundInputs: Set<String> = [
        "inputFaceColorMatrixMaxLuma", "inputFaceColorMatrixMaxLumaSDR",
        "inputRingShadowOffset", "inputRingShadowStrokeWidth", "inputRingShadowBlurRadius", "inputRingShadowOpacity",
        "inputKeyFillHighlightHeight", "inputKeyFillHighlightAngle", "inputKeyFillHighlightSpread",
        "inputKeyFillHighlightSpreadSDR", "inputKeyFillHighlightAmount", "inputKeyFillHighlightEffectOffset",
        "inputKeyFillHighlightColorBias",
        "inputBlurFillLightenOpacity", "inputBlurFillDarkenOpacity", "inputBlurFillNormalOpacity",
    ]
    static let requiredBackgroundInputs = backgroundInputs.subtracting(tuningBackgroundInputs)
    static let foregroundInputs: Set<String> = [
        "inputSourceSublayerName", "inputRefractionAmount", "inputRefractionHeight", "inputRefractionOffset",
        "inputAberrationAmount", "inputAberrationHeight", "inputAberrationOffset", "inputAberrationAngle",
        "inputEdgeStart", "inputEdgeEnd", "inputEdgeOpacityStart", "inputEdgeOpacityEnd",
    ]

    let backdrop: CALayer
    let surface = CALayer()
    let unlensedContent = CALayer()
    private let background: CALayer
    private let content = CALayer()
    private let foreground: CALayer
    private let highlight: CALayer
    private let contentMask = CAShapeLayer()
    private let backdropField: CALayer
    private let backgroundField: CALayer
    private let contentField: CALayer
    private let foregroundField: CALayer
    private let runtime: RoweLensRuntime
    private var portals: [ObjectIdentifier: RoweLensPortal] = [:]
    private var unlensedPortals: [ObjectIdentifier: RoweLensPortal] = [:]

    init?(runtime: RoweLensRuntime) {
        guard let backgroundFilter = runtime.makeFilter("glassBackground", inputs: Self.requiredBackgroundInputs),
              let foregroundFilter = runtime.makeFilter("glassForeground", inputs: Self.foregroundInputs),
              let highlightFilter = runtime.makeFilter("vibrantColorMatrix", inputs: ["inputColorMatrix", "inputClamp"]),
              let backdropDisplacement = runtime.makeFilter("displacementMap", inputs: ["inputAmount", "inputSourceSublayerName"]),
              let contentDisplacement = runtime.makeFilter("displacementMap", inputs: ["inputAmount", "inputSourceSublayerName"]) else {
            return nil
        }
        self.runtime = runtime
        backdrop = runtime.layer("CABackdropLayer")
        background = runtime.layer("CABackdropLayer")
        foreground = runtime.layer("CABackdropLayer")

        let backdropEffect = runtime.effect("CASDFGlassDisplacementEffect")
        let contentEffect = runtime.effect("CASDFGlassDisplacementEffect")
        for effect in [backdropEffect, contentEffect] {
            effect.setValue(1.0, forKey: "curvature")
            effect.setValue(0.0, forKey: "angle")
            effect.setValue(0.0, forKey: "maskOffset")
        }
        backdropField = runtime.shape(size: .zero, radius: 0, effect: backdropEffect, name: "lensBackdropField")
        contentField = runtime.shape(size: .zero, radius: 0, effect: contentEffect, name: "lensContentField")
        func output() -> NSObject {
            let effect = runtime.effect("CASDFOutputEffect")
            effect.setValue(-10000.0, forKey: "minimum")
            effect.setValue(Self.renderOutset, forKey: "maximum")
            return effect
        }
        backgroundField = runtime.shape(size: .zero, radius: 0, effect: output(), name: "lensBackgroundField")
        foregroundField = runtime.shape(size: .zero, radius: 0, effect: output(), name: "lensForegroundField")

        let highlightEffect = runtime.effect("CASDFKeyFillHighlightEffect")
        highlightEffect.setValue(NSColor.white.cgColor, forKey: "keyColor")
        highlightEffect.setValue(NSColor.white.cgColor, forKey: "fillColor")
        for (key, value) in [
            "keyHeight": 1.0, "fillHeight": 1.0, "keyAngle": 0.0, "fillAngle": Double.pi,
            "keySpread": 1.396263401595464, "fillSpread": 1.396263401595464,
            "keyAmount": 0.5, "fillAmount": 0.5, "diffuseAmountScale": 0.15, "curvature": 0.75,
        ] {
            if RoweLensRuntime.hasSetter(highlightEffect, key: key) {
                highlightEffect.setValue(value, forKey: key)
            }
        }
        highlight = runtime.shape(size: .zero, radius: 0, effect: highlightEffect, name: "lensHighlight")
        let matrix: [Float] = [
            1.1201999, -0.1894, -0.019, 0, 0.1471,
            -0.0563, 0.98709995, -0.0191, 0, 0.1471,
            -0.0563, -0.1893, 1.1574, 0, 0.1471,
            0, 0, 0, 1, 0,
        ]
        let matrixValue = matrix.withUnsafeBufferPointer {
            NSValue(bytes: $0.baseAddress!, objCType: "{CAColorMatrix=ffffffffffffffffffff}")
        }
        highlightFilter.setValue(matrixValue, forKey: "inputColorMatrix")
        highlightFilter.setValue(1.0, forKey: "inputClamp")
        highlight.filters = [highlightFilter]

        for (filter, name, field) in [
            (backgroundFilter, "lensBackground", backgroundField),
            (foregroundFilter, "lensForeground", foregroundField),
            (backdropDisplacement, "lensBackdrop", backdropField),
            (contentDisplacement, "lensContent", contentField),
        ] {
            filter.setValue(name, forKey: "name")
            filter.setValue(field.name!, forKey: "inputSourceSublayerName")
        }
        let backgroundKeys = Set(backgroundFilter.value(forKey: "inputKeys") as? [String] ?? [])
        func setBackground(_ value: Any, forKey key: String) {
            if backgroundKeys.contains(key) {
                backgroundFilter.setValue(value, forKey: key)
            }
        }
        for key in [
            "inputOuterRefractionAmount", "inputOuterRefractionHeight", "inputRefractionOpacity", "inputBlurRadius",
            "inputBlurOpacity0", "inputBlurOpacity1", "inputBlurOpacity2", "inputBlurOpacity3",
            "inputFaceColorMatrixBlack", "inputBleedOpacity", "inputShadowHeight",
            "inputBlurFillLightenOpacity", "inputBlurFillDarkenOpacity", "inputBlurFillNormalOpacity",
        ] {
            setBackground(0.0, forKey: key)
        }
        for key in [
            "inputFaceOpacity", "inputFaceColorMatrixWhite", "inputFaceColorMatrixSaturation",
            "inputFaceColorMatrixMaxLuma", "inputFaceColorMatrixMaxLumaSDR",
        ] {
            setBackground(1.0, forKey: key)
        }
        setBackground(NSColor.clear.cgColor, forKey: "inputFaceColorMatrixFillColor")
        setBackground(NSColor.black.cgColor, forKey: "inputShadowColorMatrixFillColor")
        setBackground(NSValue(size: NSSize(width: 0, height: 7)), forKey: "inputShadowOffset")
        for (key, value) in [
            "inputShadowOpacity": 0.001, "inputShadowRadius": 8.0, "inputRingShadowOffset": 8.0,
            "inputRingShadowStrokeWidth": 4.0, "inputRingShadowBlurRadius": 3.0, "inputRingShadowOpacity": 0.1,
            "inputKeyFillHighlightHeight": 1.0, "inputKeyFillHighlightAngle": Double.pi / 2,
            "inputKeyFillHighlightSpread": Double.pi / 2, "inputKeyFillHighlightSpreadSDR": Double.pi * 2 / 3,
            "inputKeyFillHighlightAmount": 0.5, "inputKeyFillHighlightEffectOffset": -1.0,
            "inputKeyFillHighlightColorBias": -0.3,
        ] {
            setBackground(value, forKey: key)
        }
        for (key, value) in [
            "inputRefractionAmount": 0.0, "inputRefractionHeight": 0.0, "inputRefractionOffset": 0.0,
            "inputAberrationHeight": 0.0, "inputAberrationAngle": -Double.pi / 12,
            "inputEdgeEnd": 0.0, "inputEdgeOpacityStart": 1.0, "inputEdgeOpacityEnd": 0.0,
        ] {
            foregroundFilter.setValue(value, forKey: key)
        }
        backdropDisplacement.setValue(0.0, forKey: "inputAmount")
        contentDisplacement.setValue(0.0, forKey: "inputAmount")
        backdrop.filters = [backdropDisplacement]
        background.filters = [backgroundFilter]
        content.filters = [contentDisplacement]
        foreground.filters = [foregroundFilter]
        backdrop.addSublayer(backdropField)
        background.addSublayer(backgroundField)
        content.addSublayer(contentField)
        foreground.addSublayer(foregroundField)
        contentField.zPosition = -1
        unlensedContent.name = "lensUnlensedContent"
        for layer in [surface, content, contentMask, unlensedContent] {
            layer.anchorPoint = .zero
            layer.masksToBounds = false
        }
        content.mask = contentMask
        contentMask.fillColor = NSColor.black.cgColor
        for layer in [background, content, foreground, highlight] {
            surface.addSublayer(layer)
        }
    }

    func update(frame: CGRect, progress: CGFloat, canvasSize: CGSize, sources: [RoweLensContentSource], scale: CGFloat, animation: RoweLensAnimation) {
        let radius = frame.height / 2
        let bounds = CGRect(origin: .zero, size: frame.size)
        let fieldBounds = bounds.insetBy(dx: -Self.renderOutset, dy: -Self.renderOutset)
        unlensedContent.frame = CGRect(origin: .zero, size: canvasSize)
        animation.frame(backdrop, frame.insetBy(dx: -Self.renderOutset, dy: -Self.renderOutset), boundsOrigin: fieldBounds.origin)
        animation.frame(surface, frame)
        for layer in [backdrop, background, foreground, highlight] {
            animation.update(layer, key: "opacity", value: Float(progress))
        }
        for layer in [content, contentMask] {
            animation.frame(layer, bounds)
            layer.contentsScale = scale
        }
        for layer in [background, foreground] {
            animation.frame(layer, fieldBounds, boundsOrigin: fieldBounds.origin)
            layer.contentsScale = scale
        }
        for field in [backdropField, backgroundField, contentField, foregroundField, highlight] {
            animation.frame(field, fieldBounds, boundsOrigin: fieldBounds.origin)
            field.contentsScale = scale
            if let shape = field.sublayers?.first {
                animation.frame(shape, bounds)
                animation.update(shape, key: "cornerRadius", value: radius)
                shape.contentsScale = scale
            }
        }
        for layer in [backdrop, background, foreground] {
            layer.setValue(scale, forKey: "scale")
        }
        animation.update(contentMask, key: "path", value: CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
        animation.update(backdrop, key: "filters.lensBackdrop.inputAmount", value: 9 * progress)
        animation.update(backdropField, key: "effect.height", value: canvasSize.height * 0.75)
        animation.update(background, key: "filters.lensBackground.inputInnerRefractionAmount", value: -0.3 * radius)
        animation.update(background, key: "filters.lensBackground.inputInnerRefractionHeight", value: 0.2 * radius)
        animation.update(background, key: "filters.lensBackground.inputShadowAmount", value: 0.5 * radius)
        animation.update(content, key: "filters.lensContent.inputAmount", value: -0.4 * radius * progress)
        animation.update(contentField, key: "effect.height", value: 0.32 * radius)
        animation.update(foreground, key: "filters.lensForeground.inputAberrationAmount", value: frame.height / 19)
        animation.update(foreground, key: "filters.lensForeground.inputAberrationOffset", value: radius / 0.9)
        animation.update(foreground, key: "filters.lensForeground.inputEdgeStart", value: -0.4 * radius)
        updatePortals(sources: sources, frame: frame, progress: progress, scale: scale, animation: animation)
    }

    private func updatePortals(sources: [RoweLensContentSource], frame: CGRect, progress: CGFloat, scale: CGFloat, animation: RoweLensAnimation) {
        let identifiers = Set(sources.map { ObjectIdentifier($0.layer) })
        for identifier in Array(portals.keys) where !identifiers.contains(identifier) {
            portals.removeValue(forKey: identifier)?.remove()
            unlensedPortals.removeValue(forKey: identifier)?.remove()
        }
        for (index, source) in sources.enumerated() {
            let sourceLayer = source.layer
            let identifier = ObjectIdentifier(sourceLayer)
            let portal: RoweLensPortal
            if let existing = portals[identifier] {
                portal = existing
            } else {
                portal = RoweLensPortal(source: sourceLayer, runtime: runtime)
                portals[identifier] = portal
                let original = RoweLensPortal(source: sourceLayer, runtime: runtime)
                unlensedPortals[identifier] = original
            }
            if content.sublayers?.indices.contains(index + 1) != true || content.sublayers?[index + 1] !== portal.layer {
                content.insertSublayer(portal.layer, at: UInt32(index + 1))
            }
            portal.updateTint(source.lensedTintColor)
            portal.layer.contentsScale = scale
            if let original = unlensedPortals[identifier] {
                if unlensedContent.sublayers?.indices.contains(index) != true || unlensedContent.sublayers?[index] !== original.layer {
                    unlensedContent.insertSublayer(original.layer, at: UInt32(index))
                }
                original.updateTint(source.unlensedTintColor)
                original.layer.frame = source.frame
                original.layer.bounds = source.bounds
                original.layer.contentsScale = scale
            }
            let magnification = 1 + 0.1 * progress
            let position = CGPoint(
                x: source.magnificationCenter.x + (source.frame.midX - source.magnificationCenter.x) * magnification - frame.minX,
                y: source.magnificationCenter.y + (source.frame.midY - source.magnificationCenter.y) * magnification - frame.minY
            )
            animation.update(portal.layer, key: "bounds", value: NSValue(rect: source.bounds))
            animation.update(portal.layer, key: "position", value: NSValue(point: position))
            let contentScale = magnification * source.lensedScale
            animation.update(portal.layer, key: "transform", value: NSValue(caTransform3D: CATransform3DMakeScale(contentScale, contentScale, 1)))
        }
    }

    func remove() {
        for portal in Array(portals.values) + Array(unlensedPortals.values) {
            portal.remove()
        }
        portals.removeAll()
        unlensedPortals.removeAll()
        backdrop.removeFromSuperlayer()
        unlensedContent.removeFromSuperlayer()
        surface.removeFromSuperlayer()
    }
}

// MARK: - 5. LiquidGlassLensView Host

private final class RoweLensFlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class RoweLiquidGlassLensView: NSView {
    private struct SourceState: Equatable {
        let identifier: ObjectIdentifier
        let layerIdentifier: ObjectIdentifier?
        let frame: CGRect
        let bounds: CGRect
        let magnificationCenter: CGPoint
        let isHidden: Bool
        let lensedTintColor: NSColor?
        let unlensedTintColor: NSColor?
        let lensedScale: CGFloat
    }

    private struct State: Equatable {
        let frame: CGRect
        let progress: CGFloat
        let size: CGSize
        let scale: CGFloat
        let appearance: NSAppearance.Name
        let restingBlurRadius: CGFloat
        let restingTintColor: NSColor?
        let restingVisibility: CGFloat
        let sources: [SourceState]
    }

    let contentView: NSView = RoweLensFlippedView(frame: .zero)
    var didEnterWindow: (() -> Void)?
    private let backdropView = RoweLensFlippedView(frame: .zero)
    private let contentClipView = RoweLensFlippedView(frame: .zero)
    private let unlensedView = RoweLensFlippedView(frame: .zero)
    private let surfaceView = RoweLensFlippedView(frame: .zero)
    private let contentMask = CAShapeLayer()
    private let runtime: RoweLensRuntime
    private var state: State?
    private var surface: RoweLensSurface?
    private var restingBackdrop: RoweLensRestingBackdrop?
    private var cleanup: DispatchWorkItem?
    private var generation = 0

    static func make(frame: CGRect = .zero) -> RoweLiquidGlassLensView? {
        guard #available(macOS 26.0, *), let runtime = RoweLensRuntime.shared else {
            return nil
        }
        return RoweLiquidGlassLensView(frame: frame, runtime: runtime)
    }

    private init(frame: CGRect, runtime: RoweLensRuntime) {
        self.runtime = runtime
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        autoresizesSubviews = false
        for view in [backdropView, contentClipView, contentView, unlensedView, surfaceView] {
            view.wantsLayer = true
            view.layer?.masksToBounds = false
            view.autoresizesSubviews = false
            view.clipsToBounds = false
        }
        clipsToBounds = false
        for view in [backdropView, contentClipView, unlensedView, surfaceView] {
            addSubview(view)
        }
        contentClipView.addSubview(contentView)
        contentMask.anchorPoint = .zero
        contentMask.fillRule = .evenOdd
        contentMask.fillColor = NSColor.black.cgColor
    }

    required convenience init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            reset()
        } else {
            didEnterWindow?()
        }
    }

    func update(
        lensFrame: CGRect,
        interactionProgress: CGFloat,
        appearance: NSAppearance,
        backingScale: CGFloat,
        animation: RoweLensAnimation,
        restingBlurRadius: CGFloat = 0,
        restingTintColor: NSColor? = nil,
        restingVisibility: CGFloat = 1,
        contentSources: [RoweLensContentSourceInput]? = nil
    ) {
        guard lensFrame.width.isFinite, lensFrame.height.isFinite, lensFrame.minX.isFinite, lensFrame.minY.isFinite,
              interactionProgress.isFinite, backingScale.isFinite, restingBlurRadius.isFinite, restingVisibility.isFinite else {
            reset()
            return
        }
        let sources = (contentSources ?? contentView.subviews.map { RoweLensContentSourceInput(view: $0) }).filter {
            $0.view !== contentView && $0.view.isDescendant(of: contentView)
        }
        let sourceStates = sources.map { source -> SourceState in
            let view = source.view
            var root = view
            while let parent = root.superview, parent !== contentView {
                root = parent
            }
            let rootFrame = root.convert(root.bounds, to: contentView)
            return SourceState(
                identifier: ObjectIdentifier(view),
                layerIdentifier: view.layer.map(ObjectIdentifier.init),
                frame: view.convert(view.bounds, to: contentView),
                bounds: view.bounds,
                magnificationCenter: source.magnificationCenter ?? CGPoint(x: rootFrame.midX, y: rootFrame.midY),
                isHidden: view.isHiddenOrHasHiddenAncestor,
                lensedTintColor: source.lensedTintColor?.usingColorSpace(.sRGB),
                unlensedTintColor: source.unlensedTintColor?.usingColorSpace(.sRGB),
                lensedScale: source.lensedScale
            )
        }
        let next = State(
            frame: lensFrame,
            progress: min(1, max(0, interactionProgress)),
            size: bounds.size,
            scale: max(1, backingScale),
            appearance: appearance.name,
            restingBlurRadius: max(0, restingBlurRadius),
            restingTintColor: restingTintColor,
            restingVisibility: min(1, max(0, restingVisibility)),
            sources: sourceStates
        )
        guard next != state else { return }
        let previous = state
        state = next
        let visibleSources = zip(sources, sourceStates).compactMap { source, state -> RoweLensContentSource? in
            guard !state.isHidden, let layer = source.view.layer else { return nil }
            return RoweLensContentSource(
                layer: layer,
                frame: state.frame,
                bounds: state.bounds,
                magnificationCenter: state.magnificationCenter,
                lensedTintColor: state.lensedTintColor,
                unlensedTintColor: state.unlensedTintColor,
                lensedScale: state.lensedScale
            )
        }
        generation += 1
        cleanup?.cancel()
        cleanup = nil
        self.appearance = appearance
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in [contentClipView, unlensedView] {
            view.frame = bounds
        }
        let renderBounds = bounds.union(next.frame).insetBy(dx: -RoweLensSurface.renderOutset, dy: -RoweLensSurface.renderOutset)
        for view in [backdropView, surfaceView] {
            view.frame = renderBounds
            view.bounds = renderBounds
        }
        contentView.frame = bounds
        contentMask.frame = bounds
        contentMask.contentsScale = next.scale
        if next.restingBlurRadius > 0, next.frame.width > 0, next.frame.height > 0 {
            if restingBackdrop == nil, let backdrop = RoweLensRestingBackdrop(runtime: runtime) {
                restingBackdrop = backdrop
                backdropView.layer?.insertSublayer(backdrop.layer, at: 0)
                let initial = previous ?? next
                backdrop.update(
                    frame: initial.frame,
                    opacity: initial.restingVisibility * (1 - initial.progress),
                    blurRadius: next.restingBlurRadius,
                    tintColor: next.restingTintColor,
                    scale: next.scale,
                    animation: .immediate
                )
            }
            restingBackdrop?.update(
                frame: next.frame,
                opacity: next.restingVisibility * (1 - next.progress),
                blurRadius: next.restingBlurRadius,
                tintColor: next.restingTintColor,
                scale: next.scale,
                animation: animation
            )
        } else {
            restingBackdrop?.remove()
            restingBackdrop = nil
        }
        if next.progress > 0, surface == nil, next.frame.width > 0, next.frame.height > 0,
           let surface = RoweLensSurface(runtime: runtime) {
            self.surface = surface
            backdropView.layer?.addSublayer(surface.backdrop)
            unlensedView.layer?.addSublayer(surface.unlensedContent)
            surfaceView.layer?.addSublayer(surface.surface)
            let initialFrame = previous?.frame ?? next.frame
            surface.update(frame: initialFrame, progress: 0, canvasSize: next.size, sources: visibleSources, scale: next.scale, animation: .immediate)
            contentMask.path = maskPath(frame: initialFrame)
            surface.unlensedContent.mask = contentMask
        }
        if let surface {
            surface.update(frame: next.frame, progress: next.progress, canvasSize: next.size, sources: visibleSources, scale: next.scale, animation: animation)
            animation.update(contentMask, key: "path", value: maskPath(frame: next.frame))
        }
        CATransaction.commit()
        if next.progress == 0 {
            if animation.duration > 0, surface != nil {
                let generation = self.generation
                let cleanup = DispatchWorkItem { [weak self] in
                    guard let self, self.generation == generation, self.state?.progress == 0 else { return }
                    self.removeSurface()
                }
                self.cleanup = cleanup
                DispatchQueue.main.asyncAfter(deadline: .now() + animation.duration, execute: cleanup)
            } else {
                removeSurface()
            }
        }
    }

    private func maskPath(frame: CGRect) -> CGPath {
        let path = CGMutablePath()
        path.addRect(bounds.union(frame).insetBy(dx: -128, dy: -128))
        path.addRoundedRect(in: frame, cornerWidth: frame.height / 2, cornerHeight: frame.height / 2)
        return path
    }

    func reset() {
        cleanup?.cancel()
        cleanup = nil
        generation += 1
        state = nil
        removeSurface()
        restingBackdrop?.remove()
        restingBackdrop = nil
    }

    private func removeSurface() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentClipView.layer?.mask = nil
        contentMask.removeAllAnimations()
        surface?.remove()
        surface = nil
        cleanup = nil
        CATransaction.commit()
    }
}

// MARK: - 6. GlassSelectionLens State Machine

@MainActor
final class RoweGlassSelectionLens {
    static let growDuration: TimeInterval = 0.28
    static let travelDelay: TimeInterval = 0.08
    static let travelDuration: TimeInterval = 0.38
    static let minimumLift: TimeInterval = 0.34
    static let dropDuration: TimeInterval = 0.42
    static let restingBlurRadius: CGFloat = 14

    private struct Request {
        let selection: NSRect?
        let sources: [NSView]
        let appearance: NSAppearance
        let restingTint: NSColor
    }

    private(set) var lensView: RoweLiquidGlassLensView?
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var reduceTransparency: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }

    private weak var host: NSView?
    private weak var fallbackSelectionView: NSView?
    private var requestedMode: Bool?
    private var request: Request?
    private var liftStartedAt: CFTimeInterval?
    private var restingSelection: NSRect?
    private var travel: DispatchWorkItem?
    private var drop: DispatchWorkItem?

    init(host: NSView, fallbackSelectionView: NSView) {
        self.host = host
        self.fallbackSelectionView = fallbackSelectionView
    }

    var contentView: NSView? { lensView?.contentView }
    var liftsOnPress: Bool { lensView != nil && !reduceMotion() }

    @discardableResult
    func updateMode(content: [NSView]) -> Bool {
        let enabled: Bool
        if #available(macOS 26.0, *) {
            enabled = !reduceTransparency()
        } else {
            enabled = false
        }
        guard requestedMode != enabled, let host else {
            return false
        }
        requestedMode = enabled
        settle()
        if let lensView {
            lensView.reset()
            for view in content {
                host.addSubview(view, positioned: .below, relativeTo: lensView)
            }
            lensView.removeFromSuperview()
            self.lensView = nil
        }
        if enabled, let lens = RoweLiquidGlassLensView.make() {
            lensView = lens
            lens.didEnterWindow = { [weak self] in
                self?.refresh()
            }
            host.addSubview(lens)
            lens.frame = host.bounds
            lens.contentView.frame = host.bounds
            for view in content {
                lens.contentView.addSubview(view)
            }
        }
        fallbackSelectionView?.layer?.removeAnimation(forKey: "opacity")
        fallbackSelectionView?.layer?.opacity = lensView == nil ? 1 : 0
        return true
    }

    func update(
        selection: NSRect?,
        lifted: Bool,
        sources: [NSView],
        appearance: NSAppearance,
        restingTint: NSColor,
        animation: RoweLensAnimation
    ) {
        let request = Request(selection: selection, sources: sources, appearance: appearance, restingTint: restingTint)
        self.request = request
        let fallbackOpacity: Float = lensView == nil ? 1 : 0
        if let fallbackSelectionView, fallbackSelectionView.layer?.opacity != fallbackOpacity {
            fallbackSelectionView.layer?.removeAnimation(forKey: "opacity")
            fallbackSelectionView.layer?.opacity = fallbackOpacity
        }
        guard lensView != nil else { return }

        if lifted && liftsOnPress {
            drop?.cancel()
            drop = nil
            if liftStartedAt == nil {
                liftStartedAt = CACurrentMediaTime()
                if let resting = restingSelection, let target = selection, abs(resting.midX - target.midX) > 1 {
                    render(selection: resting, lifted: true, animation: .spring(duration: Self.growDuration))
                    let travel = DispatchWorkItem { [weak self] in
                        guard let self else { return }
                        self.travel = nil
                        if self.liftStartedAt != nil {
                            self.render(selection: self.request?.selection, lifted: true, animation: .spring(duration: Self.travelDuration))
                        }
                    }
                    self.travel = travel
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.travelDelay, execute: travel)
                    return
                }
            }
            if travel != nil { return }
            render(selection: selection, lifted: true, animation: animation)
            return
        }

        if let started = liftStartedAt {
            let remaining = Self.minimumLift - (CACurrentMediaTime() - started)
            if remaining > 0 {
                if drop != nil { return }
                if travel == nil {
                    render(selection: selection, lifted: true, animation: .spring(duration: Self.travelDuration))
                }
                let drop = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.drop = nil
                    self.liftStartedAt = nil
                    self.render(selection: self.request?.selection, lifted: false, animation: .spring(duration: Self.dropDuration))
                }
                self.drop = drop
                DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: drop)
                return
            }
            travel?.cancel()
            travel = nil
            liftStartedAt = nil
            render(selection: selection, lifted: false, animation: animation.duration > 0 ? animation : .spring(duration: Self.dropDuration))
            return
        }

        render(selection: selection, lifted: false, animation: animation)
    }

    private func render(selection: NSRect?, lifted: Bool, animation: RoweLensAnimation) {
        guard let lensView, let host, let request else { return }
        lensView.frame = host.bounds
        lensView.contentView.frame = host.bounds
        guard var frame = selection, frame.width > 0, frame.height > 0 else {
            lensView.reset()
            return
        }
        if lifted {
            let expandX = max(6, min(10, frame.height * 0.24))
            let expandY = max(5, min(8, frame.height * 0.20))
            frame = host.convert(frame, to: lensView.contentView).insetBy(dx: -expandX, dy: -expandY)
        } else {
            restingSelection = frame
            frame = host.convert(frame, to: lensView.contentView)
        }
        let contentSources = request.sources.map { view -> RoweLensContentSourceInput in
            let rect = view.convert(view.bounds, to: lensView.contentView)
            return RoweLensContentSourceInput(view: view, magnificationCenter: CGPoint(x: rect.midX, y: rect.midY))
        }
        lensView.update(
            lensFrame: frame,
            interactionProgress: lifted ? 1 : 0,
            appearance: request.appearance,
            backingScale: host.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0,
            animation: animation,
            restingBlurRadius: Self.restingBlurRadius,
            restingTintColor: request.restingTint,
            contentSources: contentSources
        )
    }

    func refresh() {
        guard let request, lensView?.window != nil else { return }
        render(selection: request.selection, lifted: liftStartedAt != nil, animation: .immediate)
    }

    private func settle() {
        travel?.cancel()
        travel = nil
        drop?.cancel()
        drop = nil
        liftStartedAt = nil
        restingSelection = nil
    }

    func reset() {
        settle()
        lensView?.reset()
    }
}

// MARK: - 7. Reusable AppKit Refracting Glass Segmented Bar

enum RoweLensSegmentDescriptor: Equatable {
    case title(String)
    case symbol(String, accessibilityLabel: String?)
}

/// Drag-over changes the lens highlight but isn't an icon activation. Only
/// committed input (including a repeat click) changes this per-segment epoch.
struct RoweMacLensIconInput: Equatable, Sendable {
    var epoch: Int = 0
    var selected: Bool = false
}

private struct RoweMacLensIconInputKey: EnvironmentKey {
    static let defaultValue = RoweMacLensIconInput()
}
extension EnvironmentValues {
    var roweMacLensIconInput: RoweMacLensIconInput {
        get { self[RoweMacLensIconInputKey.self] }
        set { self[RoweMacLensIconInputKey.self] = newValue }
    }
}

@MainActor
final class RoweLiquidGlassSegmentedNSView: NSView {
    private let selectionInset: CGFloat = 3
    private let backdropContainer = NSView()
    private var glassBackdrop: NSView?
    private let fallbackSelectionView = NSView()
    private var itemHosts: [NSHostingView<AnyView>] = []
    private lazy var lens = RoweGlassSelectionLens(host: self, fallbackSelectionView: fallbackSelectionView)

    private var descriptors: [RoweLensSegmentDescriptor] = []
    private var selectedIndex: Int = 0
    private var selectionPosition: CGFloat = 0
    private var isLifted: Bool = false
    private var controlHeight: CGFloat = 32
    private var itemRenderBuilder: ((Int, Bool) -> AnyView)?
    private var reduceMotionFlag: Bool = false
    private var renderedIconPack: IconPackChoice?
    private var iconEpochs: [Int] = []
    private var forwardedPhase: ScenePhase = .inactive
    private var artworkSuspended = false
    private var inputEnabled = true
    private var isDarkAppearance: Bool = false
    private var lastHoverHapticIndex: Int = -1

    var onSelectIndex: ((Int) -> Void)?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        clipsToBounds = false
        autoresizesSubviews = false

        backdropContainer.wantsLayer = true
        backdropContainer.layer?.masksToBounds = false
        backdropContainer.clipsToBounds = false
        addSubview(backdropContainer)
        setupOuterGlass()

        fallbackSelectionView.wantsLayer = true
        fallbackSelectionView.layer?.masksToBounds = true
        addSubview(fallbackSelectionView)

        lens.reduceMotion = { [weak self] in
            (self?.reduceMotionFlag ?? false) || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupOuterGlass() {
        glassBackdrop?.removeFromSuperview()
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = controlHeight / 2
            backdropContainer.addSubview(glass)
            glassBackdrop = glass
        } else {
            let fx = NSVisualEffectView()
            fx.material = .hudWindow
            fx.blendingMode = .withinWindow
            fx.state = .active
            fx.wantsLayer = true
            fx.layer?.cornerRadius = controlHeight / 2
            fx.layer?.cornerCurve = .continuous
            backdropContainer.addSubview(fx)
            glassBackdrop = fx
        }
    }

    func configure(
        descriptors: [RoweLensSegmentDescriptor],
        selectedIndex: Int,
        height: CGFloat,
        reduceMotion: Bool,
        iconPack: IconPackChoice,
        isDark: Bool,
        scenePhase: ScenePhase,
        artworkSuspended: Bool,
        isEnabled: Bool,
        renderItem: @escaping (Int, Bool) -> AnyView
    ) {
        let countChanged = self.descriptors.count != descriptors.count
        let selectionChanged = self.selectedIndex != selectedIndex
        let descriptorsChanged = self.descriptors != descriptors
        let appearanceChanged = self.isDarkAppearance != isDark
        let iconEnvironmentChanged = renderedIconPack != iconPack || reduceMotionFlag != reduceMotion
        let lifecycleChanged = forwardedPhase != scenePhase || self.artworkSuspended != artworkSuspended || inputEnabled != isEnabled
        renderedIconPack = iconPack
        forwardedPhase = scenePhase
        self.artworkSuspended = artworkSuspended
        inputEnabled = isEnabled

        self.descriptors = descriptors
        self.controlHeight = height
        self.reduceMotionFlag = reduceMotion
        self.isDarkAppearance = isDark
        self.itemRenderBuilder = renderItem

        if !isLifted {
            self.selectedIndex = min(max(0, selectedIndex), max(0, descriptors.count - 1))
            self.selectionPosition = CGFloat(self.selectedIndex)
        } else {
            self.selectedIndex = min(max(0, selectedIndex), max(0, descriptors.count - 1))
        }

        if countChanged {
            iconEpochs = Array(repeating: 0, count: descriptors.count)
            for host in itemHosts { host.removeFromSuperview() }
            itemHosts.removeAll()
            let container = lens.contentView ?? self
            for idx in 0..<descriptors.count {
                let host = NSHostingView(rootView: wrappedItemView(renderItem(idx, idx == self.selectedIndex), index: idx))
                host.safeAreaRegions = []
                host.sizingOptions = []
                host.wantsLayer = true
                host.layer?.masksToBounds = false
                host.clipsToBounds = false
                container.addSubview(host)
                itemHosts.append(host)
            }
        } else if descriptorsChanged || selectionChanged || appearanceChanged || iconEnvironmentChanged || lifecycleChanged {
            // Mouse-up already sets selectedIndex before writing the binding. This
            // branch therefore covers a different (external/keyboard) selection only.
            if selectionChanged && !descriptorsChanged && !iconEnvironmentChanged && !lifecycleChanged {
                recordIconCommit(at: self.selectedIndex)
            }
            refreshItemViews(activeIndex: isLifted ? Int(selectionPosition.rounded()) : self.selectedIndex)
        }

        fallbackSelectionView.layer?.backgroundColor = restingTintColor.cgColor
        fallbackSelectionView.layer?.cornerRadius = max(0, (height - selectionInset * 2) / 2)
        if #available(macOS 26.0, *), let glass = glassBackdrop as? NSGlassEffectView {
            glass.cornerRadius = height / 2
        } else {
            glassBackdrop?.layer?.cornerRadius = height / 2
        }

        let animate = selectionChanged && !countChanged && !isLifted && !reduceMotion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        updateVisualLayout(animation: animate ? .spring(duration: 0.36) : .immediate)
    }

    func iconInput(at index: Int) -> RoweMacLensIconInput {
        guard iconEpochs.indices.contains(index) else { return RoweMacLensIconInput() }
        return RoweMacLensIconInput(epoch: iconEpochs[index], selected: index == selectedIndex)
    }

    private func recordIconCommit(at index: Int) {
        // configure already resolved the system and app Reduce Motion settings.
        guard iconEpochs.indices.contains(index), case .symbol = descriptors[index],
              renderedIconPack == .iconSe, forwardedPhase == .active,
              inputEnabled, !artworkSuspended, !reduceMotionFlag else { return }
        iconEpochs[index] &+= 1
    }

    private func wrappedItemView(_ content: AnyView, index: Int) -> AnyView {
        AnyView(
            content
                .environment(\.roweMacLensIconInput, iconInput(at: index))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .ignoresSafeArea()
        )
    }

    private func refreshItemViews(activeIndex: Int) {
        guard let itemRenderBuilder else { return }
        for idx in 0..<itemHosts.count {
            itemHosts[idx].rootView = wrappedItemView(itemRenderBuilder(idx, idx == activeIndex), index: idx)
        }
    }

    private var restingTintColor: NSColor {
        isDarkAppearance
            ? NSColor.white.withAlphaComponent(0.12)
            : NSColor.black.withAlphaComponent(0.08)
    }

    private func slotFrames(for size: NSSize) -> [NSRect] {
        guard !itemHosts.isEmpty, size.width > 0 else { return [] }
        let innerWidth = max(1, size.width - selectionInset * 2)
        let slotW = innerWidth / CGFloat(itemHosts.count)
        return (0..<itemHosts.count).map { i in
            NSRect(x: selectionInset + CGFloat(i) * slotW, y: 0, width: slotW, height: size.height)
        }
    }

    private func selectionRect(at position: CGFloat, frames: [NSRect]) -> NSRect {
        guard !frames.isEmpty else { return .zero }
        let clamped = min(max(position, 0), CGFloat(frames.count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, frames.count - 1)
        let progress = clamped - CGFloat(lower)
        let minX = frames[lower].minX + (frames[upper].minX - frames[lower].minX) * progress
        let width = frames[lower].width + (frames[upper].width - frames[lower].width) * progress
        return NSRect(x: minX, y: selectionInset, width: max(0, width), height: max(0, bounds.height - selectionInset * 2))
    }

    private func position(forCenterX x: CGFloat, frames: [NSRect]) -> CGFloat {
        let centers = frames.map(\.midX)
        for index in 0..<max(centers.count - 1, 0) where x < centers[index + 1] {
            let denom = max(1, centers[index + 1] - centers[index])
            return CGFloat(index) + max(0, x - centers[index]) / denom
        }
        return CGFloat(max(centers.count - 1, 0))
    }

    private func index(at x: CGFloat, frames: [NSRect]) -> Int? {
        frames.indices.min(by: { abs(frames[$0].midX - x) < abs(frames[$1].midX - x) })
    }

    override func layout() {
        super.layout()
        updateVisualLayout(animation: .immediate)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        trackSelection(from: convert(event.locationInWindow, from: nil)) {
            window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp])
        }
    }

    // The system supplies the next native event. The regression test supplies the
    // same event types synchronously, without bringing a test window to the front.
    func trackSelection(from start: NSPoint, nextEvent: () -> NSEvent?) {
        let frames = slotFrames(for: bounds.size)
        guard inputEnabled, let pressedIndex = index(at: start.x, frames: frames) else { return }

        var position = CGFloat(pressedIndex)
        var moved = false
        lastHoverHapticIndex = pressedIndex

        lens.updateMode(content: itemHosts)
        isLifted = lens.liftsOnPress
        selectionPosition = position
        refreshItemViews(activeIndex: pressedIndex)

        let canAnimate = !reduceMotionFlag && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        updateVisualLayout(animation: canAnimate ? .spring(duration: 0.34) : .immediate)

        while let next = nextEvent() {
            guard inputEnabled else { break }
            if next.type == .leftMouseUp {
                let targetIndex = min(max(0, Int(position.rounded())), max(0, frames.count - 1))
                isLifted = false
                selectedIndex = targetIndex
                recordIconCommit(at: targetIndex)
                selectionPosition = CGFloat(targetIndex)
                refreshItemViews(activeIndex: targetIndex)
                updateVisualLayout(animation: canAnimate ? .spring(duration: 0.38) : .immediate)
                if !moved {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                }
                onSelectIndex?(targetIndex)
                return
            }

            let point = convert(next.locationInWindow, from: nil)
            moved = moved || abs(point.x - start.x) > 2
            if moved {
                let centerX = frames[pressedIndex].midX + (point.x - start.x)
                position = self.position(forCenterX: centerX, frames: frames)
                selectionPosition = position
                let nearest = min(max(0, Int(position.rounded())), max(0, frames.count - 1))
                if nearest != lastHoverHapticIndex {
                    lastHoverHapticIndex = nearest
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                    refreshItemViews(activeIndex: nearest)
                }
                updateVisualLayout(animation: .immediate)
            }
        }
        // Event tracking was interrupted: restore the committed lens position,
        // without selecting a tab, playing an icon or sending the action.
        isLifted = false
        selectionPosition = CGFloat(selectedIndex)
        refreshItemViews(activeIndex: selectedIndex)
        updateVisualLayout(animation: .immediate)
    }

    private func updateVisualLayout(animation: RoweLensAnimation) {
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }

        if lens.updateMode(content: itemHosts) {
            isLifted = false
        }

        backdropContainer.frame = bounds
        glassBackdrop?.frame = bounds

        let frames = slotFrames(for: size)
        for (host, slot) in zip(itemHosts, frames) {
            if host.frame != slot {
                host.frame = slot
            }
        }

        guard !frames.isEmpty else {
            fallbackSelectionView.isHidden = true
            lens.reset()
            return
        }

        let selRect = selectionRect(at: selectionPosition, frames: frames)
        fallbackSelectionView.isHidden = false
        if animation.duration > 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = animation.duration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                fallbackSelectionView.animator().frame = selRect
            }
        } else {
            fallbackSelectionView.frame = selRect
        }

        let appAppearance = effectiveAppearance
        lens.update(
            selection: selRect,
            lifted: isLifted,
            sources: itemHosts,
            appearance: appAppearance,
            restingTint: restingTintColor,
            animation: animation
        )
    }
}

// MARK: - 8. SwiftUI Wrapper for Any Segmented Bar in Rowe macOS & RoweShared

struct RoweLiquidGlassLensSegmentedBar<Item: Hashable>: NSViewRepresentable {
    let items: [Item]
    @Binding var selection: Item
    let height: CGFloat
    let reduceMotion: Bool
    let descriptorForItem: (Item) -> RoweLensSegmentDescriptor
    let labelBuilder: (Item, Bool) -> AnyView

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.roweIconPack) private var iconPack
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.roweArtworkSuspended) private var artworkSuspended
    @Environment(\.roweReduceAnimations) private var appReduceAnimations
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    func makeNSView(context: Context) -> RoweLiquidGlassSegmentedNSView {
        let view = RoweLiquidGlassSegmentedNSView(frame: .zero)
        view.onSelectIndex = { idx in
            guard items.indices.contains(idx) else { return }
            let target = items[idx]
            if selection != target {
                selection = target
            }
        }
        return view
    }

    func updateNSView(_ nsView: RoweLiquidGlassSegmentedNSView, context: Context) {
        let currentItems = items
        nsView.onSelectIndex = { idx in
            guard currentItems.indices.contains(idx) else { return }
            let target = currentItems[idx]
            if selection != target {
                selection = target
            }
        }
        let selectedIdx = currentItems.firstIndex(of: selection) ?? 0
        let descriptors = currentItems.map(descriptorForItem)
        let quiet = reduceMotion || appReduceAnimations || systemReduceMotion
        nsView.configure(
            descriptors: descriptors,
            selectedIndex: selectedIdx,
            height: height,
            reduceMotion: quiet,
            iconPack: iconPack,
            isDark: colorScheme == .dark,
            scenePhase: scenePhase,
            artworkSuspended: artworkSuspended,
            isEnabled: isEnabled,
            renderItem: { idx, isSelected in
                guard currentItems.indices.contains(idx) else { return AnyView(EmptyView()) }
                // NSHostingView creates a separate SwiftUI root. Forward the app's
                // settings on first render and whenever the user changes packs.
                return AnyView(labelBuilder(currentItems[idx], isSelected)
                    .environment(\.roweIconPack, iconPack)
                    .environment(\.roweReduceAnimations, quiet)
                    .environment(\.isEnabled, isEnabled)
                    .environment(\.scenePhase, scenePhase)
                    .environment(\.roweArtworkSuspended, artworkSuspended)
                    .environment(\.colorScheme, colorScheme))
            }
        )
    }
}
#endif
