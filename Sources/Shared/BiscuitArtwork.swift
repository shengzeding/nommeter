// The menu tin and desktop widget use the same cookie cutter, face and bake.
enum BiscuitArtwork {
    static let bear = "M0-7.4Q1.9-7.5 3.5-7C5.2-11.2 10.6-9.7 10-5.8Q9.9-4 8.5-3C10.5.8 9.6 4.8 6.8 7.1C3.6 9.6-3.6 9.6-6.8 7.1C-9.6 4.8-10.5.8-8.5-3Q-9.9-4-10-5.8C-10.6-9.7-5.2-11.2-3.5-7Q-1.9-7.5 0-7.4Z"
    static let crust = "#bc7b37"
    static let thickness = 1.55

    static func definitions(weekly: Bool) -> String {
        let edge = weekly ? "#b2783e" : "#d48c37"
        let honey = weekly ? "#e3aa63" : "#f5bd62"
        let center = weekly ? "#efc385" : "#ffcf81"
        return """
        <g id="crumb" opacity=".32"><path d="M-7-5l.8-.3m4 1.1.5-.3m7.2 6.7.7-.4m-8.5 1.7.7.2m8.8-10.1.5.2" stroke="#bd822f" stroke-width=".43" stroke-linecap="round" fill="none"/>
        <path d="M-5.9-6.8l.8-.2m5.4 2.5.8-.1m-6.6 7.3.6-.3m8.7 2.1.8-.4" stroke="#fff0bd" stroke-width=".55" stroke-linecap="round" fill="none"/></g>
        <radialGradient id="baked" cx="47%" cy="42%" r="60%"><stop stop-color="\(center)"/><stop offset=".63" stop-color="\(honey)"/><stop offset="1" stop-color="\(edge)"/></radialGradient>
        """
    }

    static func face(index: Int) -> String {
        """
        <use href="#crumb" transform="translate(\(Double(index % 3) * 0.42) 0)"/>
        <g fill="#684020"><circle cx="-3.35" cy="-.45" r="1.04"/><circle cx="3.35" cy="-.45" r="1.04"/>
        <path d="M-1.45 1.45Q0 .96 1.45 1.45Q1.6 1.8 .24 3.22Q0 3.45-.24 3.22Q-1.6 1.8-1.45 1.45Z"/></g>
        """
    }
}
