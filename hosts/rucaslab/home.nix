# The start of something...good?
{ pkgs, inputs, ... }:
{
  imports = [
    ../../modules/cli
    ../../modules/shell/zsh
  ];

  programs.home-manager.enable = true;

  programs.claude-code-custom = {
    enable = true;
    model = "claude-opus-5";
    plugins.adhd.enable = true;
    plugins.ponytail.enable = true;
    remoteControl = {
      enable = true;
      name = "rucaslab";
      directory = "/home/lucas/Code";
    };
    # note, commit, and resolve-conflicts are enabled by default
    mcpServers = {
      fetch.enable = true;
      git.enable = true;
      time.enable = true;
      github.enable = true;
      nixos.enable = true;
      homeAssistant.enable = true;
      windmill.enable = true;
      grafana.enable = true;
    };
  };

  home = {
    username = "lucas";
    stateVersion = "23.05";
    packages = [
      (import ../../pkgs/git-wt pkgs)
      (import ../../pkgs/shortuuid pkgs)
      inputs.nxvm.packages.${pkgs.stdenv.hostPlatform.system}.default
    ];
  };

  xdg.dataFile."dict/words".source = inputs.english-words + "/words_alpha.txt";

}
