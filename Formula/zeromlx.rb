# typed: true
# frozen_string_literal: true

class Zeromlx < Formula
  desc "0MLX LLM inference server for Apple Silicon (Quicksilver backend)"
  homepage "https://github.com/quicksilver-ai/omlx"
  url "https://github.com/quicksilver-ai/omlx/archive/<OMLX_RELEASE_COMMIT>.tar.gz"
  version "0.8.9"
  sha256 "<OMLX_RELEASE_TARBALL_SHA256>"
  license "Apache-2.0"

  head "https://github.com/quicksilver-ai/omlx.git", branch: "main"

  option "with-custom-kernel",
         "Compile legacy native C++ extensions (requires full Xcode with the Metal toolchain)"
  option "with-grammar",
         "Install xgrammar for grammar-constrained structured output (requires torch, ~2 GB)"

  depends_on "rust" => :build
  depends_on arch: :arm64
  depends_on macos: :sequoia
  depends_on "python@3.11"

  # Rewriting the @rpath dylib ID of a prebuilt wheel without header room fails install.
  preserve_rpath

  # macOS 27's `strip` corrupts dynamic offsets in Mach-O libraries
  # (llvm/llvm-project#203678), and Homebrew's cleaning pass strips rpath
  # fixups and dist-info/RECORD files inside the venv. Keep libexec intact.
  skip_clean "libexec"

  # Bootstrap pip 26.3.1 first: pip 24.1..25.3 fail with InvalidVersion('music')
  # on mlx-audio's Metadata-Version 2.4 optional-dependency markers.
  resource "pip" do
    url "https://files.pythonhosted.org/packages/81/58/267b69da183283de67d6f1567dca30b7725f556a5a96451a096e426097e4/" \
        "pip-26.3.1-py3-none-any.whl"
    sha256 "5a08f47025d7d2502ca1434017098ba9ad26ab253cbfde8065aa4accc0d22afb"
  end

  # Hash-pinned prebuilt Quicksilver MLX wheel (libquicksilver.dylib, macOS 27.2+ arm64).
  resource "mlx-quicksilver" do
    url "https://github.com/quicksilver-ai/quicksilver/releases/download/mlx-v0.33.0-qs.1/" \
        "mlx-0.33.0%2Bquicksilver.1-cp311-cp311-macosx_27_0_arm64.whl"
    sha256 "e30197d474aef7791fd09a439ac5afb87e7e61748f0082bae0d8113a25d90bac"
  end

  # Kokoro's English G2P path uses misaki + spaCy. Bundle the spaCy language
  # model so the first TTS request does not download into the Homebrew venv at runtime.
  resource "en-core-web-sm" do
    url "https://github.com/explosion/spacy-models/releases/download/" \
        "en_core_web_sm-3.8.0/en_core_web_sm-3.8.0-py3-none-any.whl"
    sha256 "1932429db727d4bff3deed6b34cfc05df17794f4a52eeb26cf8928f7c1a0fb85"
  end

  service do
    run [opt_bin/"0mlx", "serve"]
    keep_alive true
    working_dir var
    process_type :interactive
    log_path var/"log/0mlx.log"
    error_log_path var/"log/0mlx.log"
    environment_variables PATH:            std_service_path_env,
                          OMLX_SUPERVISED: "launchd"
  end

  def install
    if MacOS.version < "27.2"
      odie "0MLX with Quicksilver Metal wheels requires macOS 27.2 or newer (detected macOS #{MacOS.version})."
    end

    python3 = formula_opt_bin("python@3.11")/"python3.11"
    system python3, "-m", "venv", libexec

    pip_wheel = buildpath/"pip-26.3.1-py3-none-any.whl"
    cp resource("pip").cached_download, pip_wheel
    system libexec/"bin/python", "-I", "-m", "pip", "install", "--no-deps", pip_wheel

    ENV.append "LDFLAGS", "-Wl,-headerpad_max_install_names"
    ENV.append "RUSTFLAGS", "-C link-arg=-Wl,-headerpad_max_install_names"

    no_binary = "cohere_melody,pydantic-core,rpds-py,tiktoken"
    pip_flags = []
    if MacOS.version >= "27"
      no_binary += ",tokenizers"
      ENV["CARGO_PROFILE_RELEASE_STRIP"] = "false"
      ENV["MATURIN_STRIP"] = "false"
      pip_flags << "--no-cache-dir"
    end

    pip_install = [libexec/"bin/pip", "install", *pip_flags, "--no-binary", no_binary]

    if build.with?("custom-kernel")
      odie <<~EOS
        --with-custom-kernel builds legacy native C++ extensions against stock Apple MLX
        and is incompatible with 0MLX's Quicksilver (libquicksilver.dylib) backend.

        Install 0MLX without --with-custom-kernel (0MLX's mx.fast.metal_kernel ports
        run directly on Quicksilver with zero Xcode build):

          brew install quicksilver-ai/tap/zeromlx
      EOS
    end

    extras = build.with?("grammar") ? "audio,cluster,grammar" : "audio,cluster"
    system(*pip_install, "#{buildpath}[#{extras}]")

    # Replace stock PyPI mlx/mlx-metal with the hash-pinned prebuilt Quicksilver MLX wheel
    # (libquicksilver.dylib) and fail closed via omlx.backend_guard if +quicksilver is not active.
    system libexec/"bin/pip", "uninstall", "-y", "mlx", "mlx-metal"
    mlx_qs_wheel = buildpath/"mlx-0.33.0+quicksilver.1-cp311-cp311-macosx_27_0_arm64.whl"
    cp resource("mlx-quicksilver").cached_download, mlx_qs_wheel
    system libexec/"bin/pip", "install", "--no-deps", mlx_qs_wheel
    system libexec/"bin/python", "-I", "-c",
           "from omlx.backend_guard import require_quicksilver_backend; " \
           "ver = require_quicksilver_backend(); " \
           "assert '+quicksilver' in ver, ver"

    spacy_model_wheel = buildpath/"en_core_web_sm-3.8.0-py3-none-any.whl"
    cp resource("en-core-web-sm").cached_download, spacy_model_wheel
    system libexec/"bin/pip", "install", "--no-deps", spacy_model_wheel
    system libexec/"bin/python", "-c", "import spacy; spacy.load('en_core_web_sm')"

    bin.install_symlink libexec/"bin/0mlx"

    return if build.without?("grammar")

    python = libexec/"bin/python"
    site = Utils.safe_popen_read(
      python, "-c", "import site; print(site.getsitepackages()[0])"
    ).chomp

    if build.with?("grammar")
      ohai "Patching xgrammar macOS arm64 wheel"
      tvmlib = Utils.safe_popen_read(
        python, "-c",
        "import os, tvm_ffi; print(os.path.join(os.path.dirname(tvm_ffi.__file__), 'lib'))"
      ).chomp
      dylib = "#{site}/xgrammar/libxgrammar_bindings.dylib"
      dist_dirs = Dir["#{site}/xgrammar-*.dist-info"]

      odie "xgrammar dylib not found at #{dylib}" unless File.exist?(dylib)
      odie "xgrammar dist-info not found under #{site}" if dist_dirs.empty?

      rpaths = Utils.safe_popen_read("/usr/bin/otool", "-l", dylib)
      if rpaths.exclude?(tvmlib)
        system "/usr/bin/install_name_tool", "-add_rpath", tvmlib, dylib
        system "/usr/bin/codesign", "--force", "--sign", "-", dylib
      end

      record = "#{dist_dirs.first}/RECORD"
      if !File.exist?(record) || File.read(record).exclude?("libxgrammar_bindings.dylib")
        File.open(record, "a") { |f| f.puts "xgrammar/libxgrammar_bindings.dylib,," }
      end

      system python, "-c", "import xgrammar; print('xgrammar import OK')"
    end
  end

  def caveats
    <<~EOS
      0MLX has been installed as `0mlx` running on Quicksilver (libquicksilver.dylib).

      Start the server in the foreground:
        0mlx serve --model-dir ~/models

      Or run it as a managed background service:
        0mlx start
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/0mlx --version")
    system libexec/"bin/python", "-I", "-c",
           "from omlx.backend_guard import require_quicksilver_backend; " \
           "ver = require_quicksilver_backend(); " \
           "assert '+quicksilver' in ver, ver"
    system libexec/"bin/python", "-c",
           "import pathlib, omlx_web; " \
           "assert (pathlib.Path(omlx_web.__file__).parent / 'templates/dashboard.html').is_file()"
    system libexec/"bin/python", "-c",
           "from omlx.cli import _brew_service_name; assert _brew_service_name() == 'zeromlx'"
    system libexec/"bin/python", "-c",
           "import spacy; spacy.load('en_core_web_sm')"
  end
end
