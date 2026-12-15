import CmdPocketKit

// Shared copy (UI §11): module and action names, permission and warning strings.

extension ModuleID {
    var title: String {
        switch self {
        case .windows: return L("Cửa sổ", "Windows")
        case .altTab: return L("Chuyển cửa sổ", "Window Switcher")
        case .finder: return "Finder"
        case .screenshot: return L("Chụp màn hình", "Screenshot")
        case .keepAwake: return L("Giữ máy thức", "Stay Awake")
        case .otp: return L("Mã 2FA", "2FA Codes")
        }
    }

    var symbol: String {
        switch self {
        case .windows: return "rectangle.split.2x1"
        case .altTab: return "rectangle.on.rectangle"
        case .finder: return "scissors"
        case .screenshot: return "camera.viewfinder"
        case .keepAwake: return "sun.max"
        case .otp: return "key"
        }
    }

    var desc: String {
        switch self {
        case .windows: return L("Chia nửa, góc, phóng to và xếp chồng cửa sổ bằng phím tắt.", "Snap, maximize and cascade windows with shortcuts.")
        case .altTab: return L("Chuyển qua từng cửa sổ bằng ⌘Tab hoặc vuốt 3 ngón.", "Switch between individual windows with ⌘Tab or a 3-finger swipe.")
        case .finder: return L("Cắt và dán file trong Finder bằng ⌘X, ⌘V.", "Cut and paste files in Finder with ⌘X and ⌘V.")
        case .screenshot: return L("Chụp một vùng, chú thích rồi chép hoặc lưu.", "Capture an area, annotate it, then copy or save.")
        case .keepAwake: return L("Giữ màn hình sáng và giữ máy chạy khi gập nắp.", "Keep the display on and the Mac running with the lid closed.")
        case .otp: return L("Xem mã xác thực 2 bước trên menu bar, mở bằng Touch ID.", "Two-factor codes in the menu bar, unlocked with Touch ID.")
        }
    }
}

extension Action {
    var title: String {
        switch self {
        case .snapLeft: return L("Nửa trái", "Left Half")
        case .snapRight: return L("Nửa phải", "Right Half")
        case .snapTop: return L("Nửa trên", "Top Half")
        case .snapBottom: return L("Nửa dưới", "Bottom Half")
        case .maximize: return L("Phóng to", "Maximize")
        case .center: return L("Căn giữa", "Center")
        case .cornerTL: return L("Góc trên trái", "Top Left")
        case .cornerTR: return L("Góc trên phải", "Top Right")
        case .cornerBL: return L("Góc dưới trái", "Bottom Left")
        case .cornerBR: return L("Góc dưới phải", "Bottom Right")
        case .restore: return L("Khôi phục khung cũ", "Restore Previous Frame")
        case .nextDisplay: return L("Sang màn hình kế", "Next Display")
        case .prevDisplay: return L("Sang màn hình trước", "Previous Display")
        case .cascadeForward: return L("Xếp chồng từ trên trái", "Cascade from Top Left")
        case .cascadeBackward: return L("Xếp chồng từ dưới phải", "Cascade from Bottom Right")
        case .cascadeWider: return L("Cột dọc rộng hơn", "Wider Portrait Column")
        case .cascadeNarrower: return L("Cột dọc hẹp hơn", "Narrower Portrait Column")
        case .swapUp: return L("Đổi chỗ với cửa sổ trên", "Swap with Window Above")
        case .swapDown: return L("Đổi chỗ với cửa sổ dưới", "Swap with Window Below")
        case .altTabCmd, .altTabOpt: return L("Mở trình chuyển cửa sổ", "Open Window Switcher")
        case .finderCut: return L("Cắt", "Cut")
        case .finderPaste: return L("Chuyển mục đã cắt vào đây", "Move Cut Items Here")
        case .screenshot: return L("Chụp vùng màn hình", "Capture Area")
        }
    }
}

enum Copy {
    static let needAX = L("Cần quyền Trợ năng", "Needs Accessibility permission")
    static let needSR = L("Cần quyền Ghi màn hình", "Needs Screen Recording permission")
    static let openSettings = L("Mở Cài đặt", "Open Settings")
    static let noThumbs = L("Chưa có quyền Ghi màn hình: chỉ hiện icon, không có ảnh thu nhỏ.", "No Screen Recording permission: icons only, no thumbnails.")
    // A grant made for an earlier build with another signature stays "on" in the list but doesn't apply to this one.
    static let axStale = L("Đã bật mà vẫn báo thiếu? Xoá CmdPocket khỏi danh sách (−) rồi thêm lại.",
                           "Already on but still listed as missing? Remove CmdPocket from the list (−), then add it again.")
    static let axWhy = L("Cho phím tắt, chia cửa sổ và Finder.", "For shortcuts, window snapping and Finder.")
    static let srRelaunch = L("Có thể cần mở lại CmdPocket sau khi cấp.", "You may need to reopen CmdPocket after granting.")
    static let srWhy = L("Cho chụp màn hình và ảnh thu nhỏ cửa sổ.", "For screenshots and window thumbnails.")
    static let lidWarnShort = L("Vẫn toả nhiệt — đừng bỏ vào balo.", "Still gets warm — keep it out of a bag.")
    static let lidWarn = L("Máy vẫn toả nhiệt khi gập — đừng bỏ vào balo.", "Your Mac still gets warm when closed — don't put it in a bag.")
    static let currentDisplayOnly = L("Chỉ cửa sổ trên màn hình hiện tại", "Only windows on the current display")
    static func switcherTrigger(_ replaceCmdTab: Bool) -> String { replaceCmdTab ? "⌥Tab · ⌘Tab" : "⌥Tab" }

}
