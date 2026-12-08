{
  description = "Reproducible development environments with Nix flakes";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
    }:
    # Restrict to supported systems: current Nixpkgs no longer supports
    # x86_64-darwin, which would break `nix flake check --all-systems`.
    flake-utils.lib.eachSystem
      [
        "x86_64-linux"
        "aarch64-linux"
      ]
      (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          lib = pkgs.lib;

          # Each profile adds packages on top of the common tools.
          profiles = {
            default = {
              description = "Basic dev tools";
              packages = [ ];
              smoke = [ ];
            };

            python = {
              description = "Python development";
              # Language tooling only; project libraries are managed with `uv`.
              packages = with pkgs; [
                python-launcher
                python3Packages.pylint
              ];
              # Commands run by CI to check that the tools actually start.
              smoke = [
                "pylint --version"
                "command -v py"
              ];
            };

            docker = {
              description = "Containerization";
              packages = with pkgs; [
                docker
                docker-compose
                docker-buildx
                hadolint
                crane
              ];
              # Commands run by CI to check that the tools actually start.
              smoke = [
                "docker --version"
                "docker-compose --version"
                "docker buildx version"
                "hadolint --version"
                "crane version"
              ];
            };

            hugo = {
              description = "Hugo & static sites";
              packages = with pkgs; [
                hugo
                go
                libwebp
                imagemagick
              ];
              # Commands run by CI to check that the tools actually start.
              smoke = [
                "hugo version"
                "go version"
                "cwebp -version"
                "magick -version"
              ];
            };

            devops = {
              description = "Infrastructure";
              packages = with pkgs; [
                opentofu
                kubectl
                talosctl
                k9s
                jq
                kubernetes-helm
                tflint
                terraform-docs
                kube-score
                kubeconform
                helm-docs
                yamllint
                awscli2
                renovate
                updatecli
                glab
                jsonnet
                jsonnet-bundler
                dnsutils
              ];
              # Commands run by CI to check that the tools actually start.
              smoke = [
                "tofu version"
                "kubectl version --client"
                "talosctl version --client"
                "k9s version"
                "helm version"
                "tflint --version"
                "terraform-docs --version"
                "kube-score version"
                "kubeconform -v"
                "helm-docs --version"
                "yamllint --version"
                "aws --version"
                "renovate --version"
                "updatecli version"
                "glab --version"
                "jsonnet --version"
                "jb --version"
                "dig -v"
              ];
            };

            security = {
              description = "Security auditing";
              packages = with pkgs; [
                osv-scanner
                pip-audit
                gitleaks
                nmap
              ];
              # Commands run by CI to check that the tools actually start.
              smoke = [
                "osv-scanner --version"
                "pip-audit --version"
                "gitleaks version"
                "nmap --version"
              ];
            };
          };

          # Common tools available in every profile.
          commonPackages = with pkgs; [
            fish
            wget
            curl
            shellcheck
            unzip
            htop
            btop
            nano
            cacert
            gnupg
            ncdu
            git
            fastfetch
            nodejs_24 # LTS; pinned so lock updates do not change the major version
            yq
            bitwarden-cli
            python3
            uv
          ];

          # Smoke tests for the common tools, run in every profile.
          commonSmoke = [
            "fish --version"
            "git --version"
            "curl --version"
            "shellcheck --version"
            "yq --version"
            "bw --version"
            "node --version"
            "python3 --version"
            "uv --version"
          ];

          # Prefix the prompt with the active profile name.
          promptHook = profileName: ''
            export NIXPKGS_PROFILE="${profileName}"
            case "$TERM" in
            xterm-color | *-256color) color_prompt=yes ;;
            esac
            if [ "$color_prompt" = yes ]; then
              export PS1="\[\033[90m\][$NIXPKGS_PROFILE]\[\033[0m\] $PS1"
            else
              export PS1="[$NIXPKGS_PROFILE] $PS1"
            fi
          '';

          # Fish ignores PS1, so wrap its prompt to show the profile name.
          fishPrompt = ''
            functions -c fish_prompt __nixpkgs_orig_prompt
            function fish_prompt
              set_color brblack
              echo -n "[$NIXPKGS_PROFILE] "
              set_color normal
              __nixpkgs_orig_prompt
            end
          '';

          # Drop into Fish automatically, only in interactive shells so that
          # `nix develop --command ...` still runs its command.
          # Opt out with NIXPKGS_NO_FISH=1.
          fishLaunch = ''
            case "$-" in
            *i*)
              if [ -z "''${NIXPKGS_NO_FISH:-}" ] \
                && command -v fish >/dev/null 2>&1 \
                && [ "$SHELL" != "$(command -v fish)" ]; then
                exec fish --init-command ${lib.escapeShellArg fishPrompt}
              fi
              ;;
            esac
          '';

          mkDevShell =
            name: profile:
            pkgs.mkShellNoCC {
              packages = commonPackages ++ profile.packages;
              # Script run by CI inside the shell; stops at the first failure.
              passthru.smokeScript =
                "set -e\n"
                + lib.concatMapStringsSep "\n" (c: "echo '+ ${c}'; ${c} >/dev/null") (commonSmoke ++ profile.smoke);
              shellHook = ''
                ${promptHook name}
                echo ""
                echo "Welcome to the ${name} development environment! (${profile.description})"
                echo ""
                ${fishLaunch}
              '';
            };
        in
        {
          devShells = lib.mapAttrs mkDevShell profiles;

          formatter = pkgs.nixfmt;

          # Pin the formatting check to x86_64-linux: it is platform-independent,
          # and defining it per-system would make `--all-systems` try to build
          # the aarch64 variant on the x86_64 CI runner and fail.
          checks = lib.optionalAttrs (system == "x86_64-linux") {
            formatting = pkgs.runCommand "check-formatting" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
              nixfmt --check ${./flake.nix}
              touch $out
            '';
          };
        }
      );
}
