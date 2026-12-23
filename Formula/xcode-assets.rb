# Homebrew formula. This repository is its own tap:
#   brew tap ezefranca/xcode-assets https://github.com/ezefranca/xcode-assets
#   brew trust ezefranca/xcode-assets   # Homebrew asks this once for a tap that is not its own
#   brew install xcode-assets
class XcodeAssets < Formula
  desc "Find unused, duplicate, missing and broken assets of an Xcode project; CLI and MCP server"
  homepage "https://github.com/ezefranca/xcode-assets"
  url "https://github.com/ezefranca/xcode-assets.git", tag: "0.1.0"
  license "MIT"
  head "https://github.com/ezefranca/xcode-assets.git", branch: "main"

  depends_on xcode: ["15.3", :build]
  depends_on :macos

  def install
    system "swift", "build", "--disable-sandbox", "-c", "release"
    bin.install ".build/release/xcode-assets"
    # The agent skill; `xcode-assets skill` prints it.
    pkgshare.install "skills"
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/xcode-assets --version").strip
    assert_match "\"name\" : \"scan\"", shell_output("#{bin}/xcode-assets mcp --tools")
  end
end
