if [[ -z ${CLAUDECODE-} ]]; then
    claude() {
        local bin name without=()
        bin=$(type -P claude)
        if [[ -z $bin ]]; then
            echo "claude binary not found on PATH" >&2
            return 127
        fi
        if [[ -e $HOME/.config/dotfiles/agents-name-secrets ]]; then
            local IFS=' '
            for name in BASH_ENV ${__DOTFILES_KEYS-}; do
                without+=(-u "$name")
            done
            set -- env "${without[@]}" "$bin" "$@"
        else
            set -- "$bin" "$@"
        fi
        __dev_slice_run "$@"
    }
fi
