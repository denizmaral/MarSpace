import Common

extension Workspace {
    @MainActor var rootTilingContainer: TilingContainer {
        let containers = children.filterIsInstance(of: TilingContainer.self)
        switch containers.count {
            case 0:
                // A workspace that scrolled keeps scrolling when it's used again (see WorkspaceLayoutMemory)
                return chosenOrDefaultLayout == .scrolling
                    ? TilingContainer(parent: self, adaptiveWeight: 1, .h, .scrolling, index: INDEX_BIND_LAST) // Columns go sideways
                    : TilingContainer(parent: self, adaptiveWeight: 1, defaultRootOrientation, config.defaultRootContainerLayout, index: INDEX_BIND_LAST)
            case 1:
                return containers.singleOrNil().orDie()
            default:
                die("Workspace must contain zero or one tiling container as its child")
        }
    }

    @MainActor
    var floatingWindows: [Window] {
        floatingWindowsContainer.children.filterIsInstance(of: Window.self)
    }

    /// Doesn't create the floating container (the getter of ``floatingWindows`` does)
    @MainActor
    var floatingWindowsIfAny: [Window] {
        children.lazy.compactMap { $0 as? FloatingWindowsContainer }.first?.children.filterIsInstance(of: Window.self) ?? []
    }

    /// What the panel shows of the workspace: the windows that are seen there, also while another macOS Space is shown. The
    /// tiling ones first, then the floating ones and the ones in macOS fullscreen. Not the windows of an app that the user hid
    @MainActor
    var windowsOfThePanel: [Window] {
        var (tiling, floating, fullscreen): ([Window], [Window], [Window]) = ([], [], [])
        for window in allLeafWindowsRecursive where window.lifeStatus.isWindowOfItsOwn {
            switch window.windowParentCases {
                case .tilingContainer: tiling.append(window)
                case .floatingWindowsContainer: floating.append(window)
                case .macosFullscreenWindowsContainer: fullscreen.append(window)
                case .macosHiddenAppsWindowsContainer: break
                case .macosMinimizedWindowsContainer, .macosPopupWindowsContainer, nil: break // On no workspace
            }
        }
        return tiling + floating + fullscreen
    }

    @MainActor
    var floatingWindowsContainer: FloatingWindowsContainer {
        let containers = children.filterIsInstance(of: FloatingWindowsContainer.self)
        return switch containers.count {
            case 0: FloatingWindowsContainer(parent: self)
            case 1: containers.singleOrNil().orDie()
            default: dieT("Workspace must contain zero or one FloatingWindowsContainer")
        }
    }

    @MainActor var macOsNativeFullscreenWindowsContainer: MacosFullscreenWindowsContainer {
        let containers = children.filterIsInstance(of: MacosFullscreenWindowsContainer.self)
        return switch containers.count {
            case 0: MacosFullscreenWindowsContainer(parent: self)
            case 1: containers.singleOrNil().orDie()
            default: dieT("Workspace must contain zero or one MacosFullscreenWindowsContainer")
        }
    }

    @MainActor var macOsNativeHiddenAppsWindowsContainer: MacosHiddenAppsWindowsContainer {
        let containers = children.filterIsInstance(of: MacosHiddenAppsWindowsContainer.self)
        return switch containers.count {
            case 0: MacosHiddenAppsWindowsContainer(parent: self)
            case 1: containers.singleOrNil().orDie()
            default: dieT("Workspace must contain zero or one MacosHiddenAppsWindowsContainer")
        }
    }

    @MainActor var isVisible: Bool { (parent as? WorkspacesContainer)?.visibleWorkspaceNameOrStale == self.name }

    @MainActor var workspaceMonitorInfo: MonitorInfo { // todo revisit this API (rename)
        return nodeMonitorInfo.orDie() // todo
    }

    @MainActor var forceAssignedMonitorInfo: MonitorInfo? {
        guard let monitorDescriptions = config.workspaceToMonitorForceAssignment[name] else { return nil }
        let sortedMonitors = globalSortedMonitorInfos
        return monitorDescriptions.lazy
            .compactMap { $0.resolveMonitorInfo(sortedMonitors: sortedMonitors) }
            .first
    }
}
