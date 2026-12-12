struct RefreshThrottle {
    private var last = -Double.infinity

    mutating func accept(_ now: Double, immediate: Bool) -> Bool {
        guard immediate || now - last >= 0.2 else { return false }
        last = now
        return true
    }
}
