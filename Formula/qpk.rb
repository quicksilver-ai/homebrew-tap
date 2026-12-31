# typed: true
# frozen_string_literal: true

class Qpk < Formula
  desc "Quickpack package manager and hardware probe CLI for Quicksilver"
  homepage "https://github.com/quicksilver-ai/quicksilver"
  version "0.7.1"
  license "Apache-2.0"

  on_macos do
    depends_on arch: :arm64

    on_arm do
      url "https://github.com/quicksilver-ai/quicksilver/releases/download/qpk-v#{version}/qpk-#{version}-darwin-arm64.tar.gz"
      sha256 "06775c4f45a51f908bf1628b83708ae988e584ea4631fc226ef2f106df1c5634"
    end
  end

  on_linux do
    on_intel do
      url "https://github.com/quicksilver-ai/quicksilver/releases/download/qpk-v#{version}/qpk-#{version}-linux-x86_64.tar.gz"
      sha256 "7e8e332d5cb7e6bdf75f0c01f65d4e49765766e7ebd2a81c32af54fda2298d8e"
    end

    on_arm do
      url "https://github.com/quicksilver-ai/quicksilver/releases/download/qpk-v#{version}/qpk-#{version}-linux-arm64.tar.gz"
      sha256 "677a9cdbda8592d4572de7e8b828482abdac2aa158397a0a4c6326bd2a1f7ff0"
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
    local_qpk = File.expand_path("~/.local/bin/qpk")
    present = File.exist?(local_qpk) || File.symlink?(local_qpk)
    return unless present

    <<~EOS
      A script-installed qpk was detected at #{local_qpk}.
      To avoid having two installations on PATH, remove only qpk's own files
      in ~/.local/bin (~/.local/bin/qpk, ~/.local/bin/quickdevice,
      ~/.local/bin/.qpk-generations, and ~/.local/bin/.qpk-install.lock).
    EOS
  end

  test do
    assert_match "qpk #{version}", shell_output("#{bin}/qpk --version 2>&1")
    assert_match "quickdevice", shell_output("#{bin}/quickdevice --version 2>&1")

    # testpath is also HOME here, and qpk refuses a project in the home folder.
    (testpath/"demo").mkpath
    cd testpath/"demo" do
      system bin/"qpk", "init", "demo"
    end
    assert_path_exists testpath/"demo/quickpack.yaml"
    assert_match "name: demo", (testpath/"demo/quickpack.yaml").read

    probe_out = shell_output("#{bin}/quickdevice probe --no-overlay --no-metal --json")
    assert_match "schema_version", probe_out
  end
end
