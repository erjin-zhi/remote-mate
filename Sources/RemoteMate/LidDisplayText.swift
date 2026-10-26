/// 面板与通知共用的合盖切换说明。
enum LidDisplayText {
    static func waitDescription(for state: LidState) -> String {
        switch state {
        case .open:
            return "虚拟屏幕等待合盖，并在供电及外接显示器条件允许后创建"
        case .unknown:
            return "暂时无法确认屏幕盖状态，确认合盖后再自动创建虚拟屏幕"
        case .unavailable:
            return "此 Mac 没有屏幕盖，合盖切换不可用"
        case .closed:
            return "虚拟屏幕等待供电及外接显示器条件允许后创建"
        }
    }
}
