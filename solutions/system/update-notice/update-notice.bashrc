if [[ $- == *i* ]]; then
    dotfiles_state=${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles
    if [ -s "$dotfiles_state/behind" ]; then
        cat "$dotfiles_state/behind" >&2
    fi
    if [ -e "$dotfiles_state/applied" ] && [ -z "$(find "$dotfiles_state/behind-checked" -mmin -60 2>/dev/null)" ]; then
        touch "$dotfiles_state/behind-checked"
        (dotfiles-update-notice "$dotfiles_state" >/dev/null 2>&1 &)
    fi
    unset dotfiles_state
fi
