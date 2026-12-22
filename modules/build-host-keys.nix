{ lib, identity }:
let
  publicKey = name: key:
    if builtins.match "[A-Za-z0-9._-]+:[A-Za-z0-9+/]{43}=" key != null then key
    else throw "identity.buildHosts.${name} is not a Nix public key in the form nix key convert-secret-to-public prints (name:base64)";
in
lib.mapAttrs publicKey (identity.buildHosts or { })
