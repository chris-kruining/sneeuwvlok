{ pkgs, ... }: {
  programs.zsh.enable = true;
  users.users.root.shell = pkgs.zsh;
}
