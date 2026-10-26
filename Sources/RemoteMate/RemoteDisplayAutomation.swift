/// 远程模式下，按合盖、供电与外接显示器状态切换虚拟屏幕。
struct RemoteDisplayAutomation {
    enum Action: Equatable { case none, start, stop }

    var isWaitingForExternalDisplay = false
    private(set) var isWaitingForLid = false
    enum PowerWaitReason { case pausedDisplay, pendingCreation }
    private(set) var powerWaitReason: PowerWaitReason?
    var isWaitingForPower: Bool { powerWaitReason != nil }
    var isDisplayPausedForPower: Bool { powerWaitReason == .pausedDisplay }
    private var previousHasExternal = false
    // 短暂读取失败不抹掉上次确认的状态，避免 open → unknown → open 被误认成开盖。
    private var previousKnownLidState: LidState = .unknown

    private var hasPendingStart: Bool {
        isWaitingForLid || isWaitingForPower || isWaitingForExternalDisplay
    }

    mutating func cancelPendingStart() {
        isWaitingForExternalDisplay = false
        isWaitingForLid = false
        powerWaitReason = nil
    }

    /// 取消合盖限制时，立即将待创建屏幕转交给供电和外接屏策略；其他偏好不切换当前屏幕。
    @discardableResult
    mutating func preferencesChanged(includeDisplay: Bool, skipIfExternal: Bool,
                                     onlyWhenLidClosed: Bool = false,
                                     remoteModeOn: Bool = false, hasExternal: Bool = false,
                                     powerAllowsDisplay: Bool = true,
                                     isActive: Bool = false, isRebuilding: Bool = false) -> Action {
        guard includeDisplay else {
            cancelPendingStart()
            return .none
        }
        if !skipIfExternal { isWaitingForExternalDisplay = false }
        guard !onlyWhenLidClosed, isWaitingForLid else { return .none }
        isWaitingForLid = false
        guard remoteModeOn, !isActive, !isRebuilding else { return .none }
        return prepareForRemoteMode(powerAllowsDisplay: powerAllowsDisplay,
                                    skipDisplay: hasExternal && skipIfExternal,
                                    isActive: isActive, isRebuilding: isRebuilding)
    }

    @discardableResult
    mutating func prepareForRemoteMode(powerAllowsDisplay: Bool, skipDisplay: Bool,
                                      isActive: Bool, isRebuilding: Bool,
                                      onlyWhenLidClosed: Bool = false, lidState: LidState = .unknown) -> Action {
        cancelPendingStart()
        let hasDisplay = isActive || isRebuilding
        if !powerAllowsDisplay {
            powerWaitReason = isActive || isRebuilding ? .pausedDisplay : .pendingCreation
            return hasDisplay ? .stop : .none
        }
        isWaitingForExternalDisplay = skipDisplay && !hasDisplay
        guard !hasDisplay, !isWaitingForExternalDisplay else { return .none }
        if onlyWhenLidClosed && lidState != .unavailable && lidState != .closed {
            // 合盖限制只控制新建，不覆盖上面的供电关闭规则，也不打断已有屏幕。
            isWaitingForLid = true
            return .none
        }
        return .start
    }

    /// 状态是否满足取决于当前屏幕和偏好，不取决于虚拟屏幕此前是否被自动跳过。
    /// 待补建标记只控制插拔行为，手动开关不应让可用的外接屏被判为缺少屏幕。
    static func isRequirementSatisfied(
        hasExternal: Bool,
        skipIfExternal: Bool,
        isActive: Bool,
        isRebuilding: Bool,
        onlyWhenLidClosed: Bool = false,
        lidState: LidState = .unknown
    ) -> Bool {
        isActive || isRebuilding || (hasExternal && skipIfExternal)
            || (onlyWhenLidClosed && lidState == .open)
    }

    mutating func environmentChanged(
        hasExternal: Bool,
        remoteModeOn: Bool,
        includeDisplay: Bool,
        skipIfExternal: Bool,
        isActive: Bool,
        isRebuilding: Bool,
        powerAllowsDisplay: Bool = true,
        onlyWhenLidClosed: Bool = false,
        lidState: LidState = .unknown,
        lidOnlyChange: Bool = false
    ) -> Action {
        let externalJustConnected = hasExternal && !previousHasExternal
        let sameKnownLidState = lidState == previousKnownLidState
        let lidJustOpened = lidState == .open && previousKnownLidState == .closed
        let lidJustClosed = lidState == .closed && previousKnownLidState != .closed
        // 即使自动化未启用也更新基线，偏好变化不能伪装成插拔或合盖事件。
        previousHasExternal = hasExternal
        if lidState != .unknown { previousKnownLidState = lidState }
        guard remoteModeOn, includeDisplay else {
            cancelPendingStart()
            return .none
        }
        // 未勾选子选项时，开合盖仅更新基线，不额外触发原有的电池/外接屏策略。
        guard onlyWhenLidClosed || !lidOnlyChange else { return .none }
        // 读数恢复到上次确认的状态不是新的开合盖；没有待恢复屏幕时保留手动选择。
        if lidOnlyChange && sameKnownLidState && !hasPendingStart { return .none }
        // 单次读取失败不是供电或插拔事件，不能因此拆屏，也不撤销原有等待。
        if lidOnlyChange && lidState == .unknown { return .none }

        let followsLid = onlyWhenLidClosed && lidState != .unavailable
        if followsLid && lidJustOpened && (isActive || isRebuilding) {
            // 确认开盖始终关闭当前屏幕；其他关闭动作仍由供电/外接屏策略决定。
            cancelPendingStart()
            isWaitingForLid = true
            return .stop
        }

        // 确认设备无屏幕盖后忽略该偏好，原来的合盖等待改由其他条件接管。
        let resumeAfterLid = onlyWhenLidClosed
            && (isWaitingForLid || (followsLid && (lidJustClosed || lidJustOpened)))
        isWaitingForLid = false

        // 电池暂停优先于拔屏补建，两个系统事件无论以什么顺序到达都不能留下虚拟屏幕。
        if !powerAllowsDisplay {
            if isActive || isRebuilding {
                powerWaitReason = .pausedDisplay
            } else if !isWaitingForPower && (isWaitingForExternalDisplay || resumeAfterLid) {
                powerWaitReason = .pendingCreation
            }
            isWaitingForExternalDisplay = false
            return isActive || isRebuilding ? .stop : .none
        }

        let resumePending = isWaitingForPower || resumeAfterLid
        powerWaitReason = nil
        if !skipIfExternal { isWaitingForExternalDisplay = false }

        if hasExternal && skipIfExternal {
            if resumePending { isWaitingForExternalDisplay = true }
            guard externalJustConnected || resumePending else { return .none }
            // 已手动关闭的虚拟屏幕不重新纳入自动切换；重建中的屏幕仍算开启。
            guard isActive || isRebuilding else { return .none }
            isWaitingForExternalDisplay = true
            return .stop
        }

        guard isWaitingForExternalDisplay || resumePending else { return .none }
        isWaitingForExternalDisplay = false
        guard !isActive, !isRebuilding else { return .none }
        // 停屏规则已经执行完毕，只在真正准备创建时检查合盖条件。
        if followsLid && lidState != .closed {
            isWaitingForLid = true
            return .none
        }
        return .start
    }
}
