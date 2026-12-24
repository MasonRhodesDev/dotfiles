{
  name = "machands";
  description = "Computer use on a Mac for agent sessions: machands.lua from hyprhands runs inside Hammerspoon, which holds Screen Recording and Accessibility under its own Developer ID, so no rebuild ever loses a grant. The machands command offers direct commands, an MCP server that Claude Code gets as a user-scope server, and the stdio protocol jev drives over ssh. The keymap's remapper passes the events machands posts.";
  platforms = [ "darwin" ];
  when.headless = false;
  requires = [ "keymap" ];

  darwin.home = { inputs, pkgs, ... }:
    let
      machands = pkgs.runCommand "machands" { } ''
        mkdir -p $out/bin
        { echo "#!${pkgs.python3}/bin/python3"; tail -n +2 ${inputs.hyprhands}/macos/machands; } > $out/bin/machands
        chmod 755 $out/bin/machands
      '';
    in
    {
      home.packages = [ machands ];
      home.file.".hammerspoon/machands.lua".source = "${inputs.hyprhands}/macos/machands.lua";

      dotfiles.mutable.".claude.json" = {
        strategy = "merge-json";
        mode = "0600";
        whenPresent = ".claude";
        json.mcpServers.machands = {
          type = "stdio";
          command = "${machands}/bin/machands";
          args = [ "mcp" ];
        };
      };
    };

  darwin.system = { pkgs, ... }: {
    dotfiles.permissions.hammerspoon-screen-recording = {
      what = "Screen & System Audio Recording for Hammerspoon";
      pane = "screen-recording";
      check = "${pkgs.coreutils}/bin/timeout 5 /Applications/Hammerspoon.app/Contents/Frameworks/hs/hs -a -q -c 'return hs.screenRecordingState(false)' </dev/null | grep -qx true";
    };
  };

  checks = { pkgs, inputs, ... }: {
    machands-sources = pkgs.runCommand "machands-sources" { nativeBuildInputs = [ pkgs.lua5_4 pkgs.python3 ]; } ''
      luac -p ${inputs.hyprhands}/macos/machands.lua
      python3 -c "import ast, sys; ast.parse(open(sys.argv[1]).read(), feature_version=(3, 9))" ${inputs.hyprhands}/macos/machands
      touch $out
    '';

    machands-grant =
      let
        grant = ((import ./default.nix).darwin.system { inherit pkgs; }).dotfiles.permissions.hammerspoon-screen-recording.check;
      in
      pkgs.runCommand "machands-grant" { } ''
        cat > hs <<'EOF'
        #!/bin/sh
        case "$(cat state) $*" in
          "running "*) echo true ;;
          "stopped -a "*) exit 75 ;;
          *) exec sleep 600 ;;
        esac
        EOF
        chmod +x hs
        cat > grant <<'EOF'
        ${builtins.replaceStrings [ "/Applications/Hammerspoon.app/Contents/Frameworks/hs/hs" ] [ "./hs" ] grant}
        EOF
        asked() { echo "$1" > state; status=0; timeout 20 bash grant || status=$?; echo "$status"; }
        [ "$(asked running)" = 0 ] || { echo "FAIL the grant is found while Hammerspoon runs"; exit 1; }
        for state in stopped stuck; do
          [ "$(asked $state)" = 1 ] || { echo "FAIL with Hammerspoon $state, the grant is reported as missing without a wait"; exit 1; }
        done
        touch $out
      '';
  };

}
