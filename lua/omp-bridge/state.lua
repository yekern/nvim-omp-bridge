-- Session-scoped runtime state. Nothing here touches disk.
return {
  -- Last successfully resolved pane (used as a discovery cache).
  pane = nil,

  -- True when state.pane was chosen explicitly (config, pane id, picker).
  -- Explicit panes stay valid across tabs; auto-discovered panes follow the
  -- active tab.
  pane_explicit = false,

  -- Last formatted message, so :OmpPreview can replay it.
  last_message = nil,

  -- Last successful send { at, kind, pane, submit, bytes }.
  last_send = nil,

  -- Last transport failure (raw result table).
  last_error = nil,

  -- Optional in-memory metadata history (no message text).
  history = {},

  -- Panes the user allowed despite not being recognised as OMP.
  confirmed_panes = {},
}
