@{
    Name      = 'claude'
    PostApply = 'Install-DbsClaudePlugins'
    Items     = @(
        @{
            Id        = 'settings'
            Type      = 'Json'
            Windows   = '%USERPROFILE%\.claude\settings.json'
            Linux     = '~/.claude/settings.json'
            Repo      = 'claude/settings.json'
            # autoMode names a specific project/cloud setup, so it stays per machine.
            LocalKeys = @('autoMode')
        }
        @{
            Id      = 'skills'
            Type    = 'Folder'
            Windows = '%USERPROFILE%\.claude\skills'
            Linux   = '~/.claude/skills'
            Repo    = 'claude/skills'
            # synced/ is account-synced by Claude itself (per-account bucket), .trash/ is Claude's trash.
            Exclude = @('synced/*', '.trash/*')
        }
    )
}
