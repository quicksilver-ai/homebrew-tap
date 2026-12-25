# typed: strict
# frozen_string_literal: true

class Qpk < Formula
  desc "Quickpack package manager and hardware probe CLI for Quicksilver"
  homepage "https://github.com/quicksilver-ai/quicksilver"
  version "0.6.0"
  license "Apache-2.0"

  on_macos do
    on_arm do
      url "https://github.com/quicksilver-ai/quicksilver/releases/download/qpk-v#{version}/qpk-#{version}-darwin-arm64.tar.gz"
      sha256 "a262307cee4ad86228e56248065f8d142d2e123f7dcb611696350e4ad7dc4cca"
    end
  end

  on_linux do
    on_intel do
      url "https://github.com/quicksilver-ai/quicksilver/releases/download/qpk-v#{version}/qpk-#{version}-linux-x86_64.tar.gz"
      sha256 "8518956d2c976319dafaadc42afb09bd8fdf33f3756b46ffe02ad073d6024452"
    end

    on_arm do
      url "https://github.com/quicksilver-ai/quicksilver/releases/download/qpk-v#{version}/qpk-#{version}-linux-arm64.tar.gz"
      sha256 "69f14ad2a8aaad4a7942143536e0b9acf25b89e8fa2e805e8e5ceb555dc09d2e"
    end
  end

  def install
    bin.install "qpk"
    bin.install "quickdevice"
    %w[LICENSE NOTICE THIRD_PARTY_NOTICES.md].each do |doc_file|
      prefix.install doc_file if File.exist?(doc_file)
    end
  end

  def caveats
    <<~EOS
      If you previously installed qpk via scripts/install-qpk.sh into ~/.local/bin,
      remove the older copy so Homebrew's qpk is unambiguous on PATH:
        rm -f ~/.local/bin/qpk ~/.local/bin/quickdevice
    EOS
  end

  test do
    assert_match "qpk #{version}", shell_output("#{bin}/qpk --version 2>&1")
    assert_match "quickdevice", shell_output("#{bin}/quickdevice --version 2>&1")
  end
end
