cask "mando" do
  version :latest
  sha256 :no_check

  url "https://github.com/Enrique53xD/mando/releases/latest/download/Mando.dmg"
  name "Mando"
  desc "Remote control from iPhone, iPad and Apple Watch"
  homepage "https://github.com/Enrique53xD/mando"

  auto_updates true
  depends_on macos: :tahoe

  app "Mando.app"

  uninstall quit: "com.enrique53xd.MacRemote"

  zap trash: [
    "~/Library/Application Support/MacRemote",
    "~/Library/Logs/MacRemote-terminals.log",
    "~/Library/Preferences/com.enrique53xd.MacRemote.plist",
  ]
end
