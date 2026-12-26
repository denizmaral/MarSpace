public let stableAeroSpaceAppId: String = "com.denizmaral.MarSpace"
#if DEBUG
    public let aeroSpaceAppId: String = "com.denizmaral.MarSpace.debug"
#else
    public let aeroSpaceAppId: String = stableAeroSpaceAppId
#endif
#if DEBUG && !README_PICTURES // They show what a user has, see script/readme-pictures.sh
    public let aeroSpaceAppName: String = "MarSpace-Debug"
#else
    public let aeroSpaceAppName: String = "MarSpace" // Based on AeroSpace (MIT). The CLI has AeroSpace's commands (`cliName`)
#endif
