extension Workspace {
    @MainActor func normalizeContainers() {
        let root = rootTilingContainer
        root.unbindEmptyAndFlattenContainersRecursive()
        // rootTilingContainer.deriveAxLifeStatusRecursive()
        if config.enableNormalizationOppositeOrientationForNestedContainers {
            root.normalizeOppositeOrientationForNestedContainersRecursive(parentOrientation: nil)
        }
    }
}

extension TilingContainer {
    /// This function has probably way too many responsibilities:
    /// 1. It unbinds empty containers
    /// 2. It flattens containers that contain only a single child (excluding the root container)
    /// 3. It sets correct lifeStatus values
    ///
    /// The order of use of the windows stays as it is: the nodes only change their place (``TreeNode/replace(with:)``, ``takeChildren(of:)``), at every
    /// level of the recursion. Each container is visited once, and a node moves up at most once per container that goes
    @MainActor fileprivate func unbindEmptyAndFlattenContainersRecursive() {
        if isRootContainer { // Special logic for root node to keep it always bound
            // The single column of a scrolling workspace stays a column: the root would take its orientation
            if layout != .scrolling, let child = children.singleOrNil() as? TilingContainer, config.enableNormalizationFlattenContainers {
                child.unbindFromParent()
                takeChildren(of: child)
                self.copyFrom(child)
                // copyFrom took the lifeStatus of the child (e.g. mustBeFlattened from the previous normalization).
                // The root is always alive, and its children may be flattened into it below
                self.lifeStatus = .alive
            }
            for child in children {
                (child as? TilingContainer)?.unbindEmptyAndFlattenContainersRecursive()
            }
            self.lifeStatus = .alive
        } else if let child = children.singleOrNil(), config.enableNormalizationFlattenContainers {
            child.unbindFromParent()
            replace(with: child) // Kill the current node
            (child as? TilingContainer)?.unbindEmptyAndFlattenContainersRecursive()
        } else {
            // Children that are flattened below are rebound to this container. Its lifeStatus from the previous
            // normalization may be stale (e.g. mustBeFlattened), and binding to not alive containers is illegal.
            // The actual lifeStatus is computed below
            lifeStatus = .alive
            if layout == .scrolling { layout = .tiles } // Only the root scrolls (e.g. a damaged file restored the tree)
            var inhabitedChildrenCount = 0
            for child in children {
                (child as? TilingContainer)?.unbindEmptyAndFlattenContainersRecursive()
                inhabitedChildrenCount += child.tilingTreeNodeCasesOrDie().isInhabited ? 1 : 0
            }
            if children.isEmpty {
                unbindFromParent()
            }
            if inhabitedChildrenCount == 1 && config.enableNormalizationFlattenContainers {
                lifeStatus = .mustBeFlattened
            } else {
                lifeStatus = inhabitedChildrenCount > 0 ? .alive : .deadOrInvisible
            }
        }
    }
}
