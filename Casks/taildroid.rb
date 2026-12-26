cask "taildroid" do
  version "1.0.0"
  sha256 :no_check

  url "https://github.com/Bvesroy/TailDroid/releases/download/v#{version}/TailDroid-#{version}.dmg"
  name "TailDroid"
  desc "Persistent macOS Android remote control over Tailscale, ADB & scrcpy"
  homepage "https://github.com/Bvesroy/TailDroid"

  depends_on macos: ">= :sonoma"
  depends_on formula: "android-platform-tools"
  depends_on formula: "scrcpy"
  depends_on formula: "tailscale"

  app "TailDroid.app"

  zap trash: [
    "~/Library/Application Support/TailDroid",
    "~/Library/LaunchAgents/com.taildroid.agent.plist",
    "~/Library/Logs/TailDroid",
  ]
end
