public enum GlassProgramWarmup {
    public static let side = 64

    public static func program() -> GlassProgram {
        let builder = GlassProgramBuilder(frame: .window([side, side]))
        builder.warmUp()
        return builder.finish() ?? GlassProgram(bounds: [], textures: [], images: [], steps: [])
    }
}
