# Sourced by shell/bashrc and install.sh on WSL2. Strips the Windows PATH that
# WSL appends to every Linux process (/etc/wsl.conf [interop] appendWindowsPath,
# default on). Left in place, Windows-side installs shadow missing Linux ones:
# `claude` and `ccstatusline` resolved to the Windows npm shims, `npm` to
# C:\Program Files\nodejs — none of which work right (or at all) from Linux.
#
# Only the interop binaries this repo actually calls survive the filter:
#   powershell.exe — wsl-bin/{xclip,wl-paste,xdg-open}
#   cmd.exe, reg.exe, explorer.exe, clip.exe — install.sh, ad-hoc use
#   wezterm.exe — `tt` in bashrc, smart-splits pane crossing
#   code — VS Code's WSL launcher
# Need another Windows dir? Append it to PATH in ~/.bashrc.local (sourced after
# this). Not done via appendWindowsPath=false because that needs sudo +
# `wsl --shutdown` and would drop the allowlisted dirs too.
__dotfiles_wsl_path() {
    local p lc out=""
    local IFS=:
    for p in $PATH; do
        lc="${p%/}"; lc="${lc,,}"
        case "$lc" in
            /mnt/[a-z]/windows|/mnt/[a-z]/windows/system32) ;;
            /mnt/[a-z]/windows/system32/windowspowershell/v1.0) ;;
            /mnt/[a-z]/program\ files/wezterm) ;;
            */microsoft\ vs\ code/bin) ;;
            /mnt/[a-z]/*) continue ;;
        esac
        case ":$out:" in *":$p:"*) continue ;; esac
        out="${out:+$out:}$p"
    done
    PATH="$out"
}
__dotfiles_wsl_path
unset -f __dotfiles_wsl_path
