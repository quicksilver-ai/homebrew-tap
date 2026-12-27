# typed: true
# frozen_string_literal: true

class Zeromlx < Formula
  desc "0MLX LLM inference server for Apple Silicon (Quicksilver fork of oMLX)"
  homepage "https://github.com/quicksilver-ai/omlx"
  url "https://github.com/quicksilver-ai/omlx/archive/e5bd856989aec37ab5bd9cf10bd1220f4fbd8ab5.tar.gz"
  version "0.8.9"
  sha256 "4d959d0b449b02edee973d7b4faed2b530450a61c71aafaa3fdad57e2fe81c6b"
  license "Apache-2.0"

  head "https://github.com/quicksilver-ai/omlx.git", branch: "main"

  option "with-custom-kernel",
         "Compile legacy native C++ extensions (requires full Xcode with the Metal toolchain)"
  option "with-grammar",
         "Install xgrammar for grammar-constrained structured output (requires torch, ~2 GB)"

  depends_on "rust" => :build
  depends_on xcode: :build if build.with?("custom-kernel")
  depends_on arch: :arm64
  depends_on macos: :sequoia
  depends_on "python@3.11"

  # macOS 27's `strip` corrupts dynamic offsets in Mach-O libraries
  # (llvm/llvm-project#203678). Skip Homebrew's post-install clean pass over
  # the venv so it never runs `strip` on the compiled dylibs.
  on_macos do
    skip_clean "libexec" if MacOS.version >= "27"
  end

  # Rewriting the @rpath dylib ID of a prebuilt wheel without header room fails install.
  preserve_rpath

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
    environment_variables PATH: std_service_path_env,
                          OMLX_SUPERVISED: "launchd"
  end

  def install
    python3 = Formula["python@3.11"].opt_bin/"python3.11"
    system python3, "-m", "venv", libexec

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
      unless quiet_system("/usr/bin/xcrun", "metal", "--version")
        odie <<~EOS
          --with-custom-kernel requires the Metal compiler, but `xcrun metal --version` failed.
          Install the Xcode Metal toolchain:

            xcodebuild -downloadComponent MetalToolchain

          Or install 0MLX without legacy native C++ extensions (0MLX's mx.fast.metal_kernel
          ports work out of the box):

            brew install quicksilver-ai/tap/0mlx
        EOS
      end

      unless (buildpath/"omlx/custom_kernels").glob("*/csrc").any?(&:directory?)
        odie "--with-custom-kernel requires custom kernel C++ sources"
      end

      ENV["OMLX_WITH_CUSTOM_KERNEL"] = "1"
      ENV.append "CMAKE_ARGS", "-DPython_EXECUTABLE=#{libexec}/bin/python"
    end

    extras = build.with?("grammar") ? "audio,cluster,grammar" : "audio,cluster"
    system(*pip_install, "#{buildpath}[#{extras}]")

    if build.with?("custom-kernel")
      Dir.chdir(libexec) do
        verify_custom_kernels(libexec/"bin/python")
      end
    end

    spacy_model_wheel = buildpath/"en_core_web_sm-3.8.0-py3-none-any.whl"
    cp resource("en-core-web-sm").cached_download, spacy_model_wheel
    system libexec/"bin/pip", "install", "--no-deps", spacy_model_wheel
    system libexec/"bin/python", "-c", "import spacy; spacy.load('en_core_web_sm')"

    if (libexec/"bin/0mlx").exist?
      bin.install_symlink libexec/"bin/0mlx"
    else
      bin.install_symlink libexec/"bin/omlx" => "0mlx"
    end
  end

  def post_install
    return if build.without?("grammar") && build.without?("custom-kernel")

    python = libexec/"bin/python"
    site = Utils.safe_popen_read(
      python, "-c", "import site; print(site.getsitepackages()[0])"
    ).chomp
    patch_xgrammar(python, site) if build.with?("grammar")
    fix_custom_kernel_rpaths(python, site) if build.with?("custom-kernel")
  end

  def caveats
    <<~EOS
      0MLX has been installed as `0mlx` (using ported mx.fast.metal_kernel kernels).

      Start the server in the foreground:
        0mlx serve --model-dir ~/models

      Or run it as a managed background service:
        0mlx start

      To run 0MLX on Quicksilver (libquicksilver), see:
        https://github.com/quicksilver-ai/omlx#run-0mlx-on-quicksilver
    EOS
  end

  def patch_xgrammar(python, site)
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
    unless rpaths.include?(tvmlib)
      system "/usr/bin/install_name_tool", "-add_rpath", tvmlib, dylib
      system "/usr/bin/codesign", "--force", "--sign", "-", dylib
    end

    record = "#{dist_dirs.first}/RECORD"
    unless File.exist?(record) && File.read(record).include?("libxgrammar_bindings.dylib")
      File.open(record, "a") { |f| f.puts "xgrammar/libxgrammar_bindings.dylib,," }
    end

    system python, "-c", "import xgrammar; print('xgrammar import OK')"
  end

  def fix_custom_kernel_rpaths(python, site)
    ohai "Adding mlx rpath to custom kernel binaries"
    mlx_lib = Utils.safe_popen_read(
      python, "-c",
      "import os, mlx.core; print(os.path.join(os.path.dirname(mlx.core.__file__), 'lib'))"
    ).chomp
    odie "mlx lib dir not found at #{mlx_lib}" unless File.directory?(mlx_lib)
    binaries = Dir["#{site}/omlx/custom_kernels/*/{_ext*.so,lib*_kernel_ops.dylib}"]
    odie "no custom kernel binaries under #{site}/omlx/custom_kernels" if binaries.empty?

    binaries.each do |lib|
      next if Utils.safe_popen_read("/usr/bin/otool", "-l", lib).include?(mlx_lib)

      system "/usr/bin/install_name_tool", "-add_rpath", mlx_lib, lib
      system "/usr/bin/codesign", "--force", "--sign", "-", lib
    end

    verify_custom_kernels(python)
  end

  def verify_custom_kernels(python)
    system python, "-c", <<~PYTHON
      from omlx.custom_kernels import native_kernel_status
      status = native_kernel_status()
      failed = {name: report["import_error"] for name, report in status.items()
                if not report["available"]}
      assert status and not failed, failed
    PYTHON
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/0mlx --version")
    system libexec/"bin/python", "-c",
           "import pathlib, omlx_web; " \
           "assert (pathlib.Path(omlx_web.__file__).parent / 'templates/dashboard.html').is_file()"
    system libexec/"bin/python", "-c",
           "import spacy; spacy.load('en_core_web_sm')"
    verify_custom_kernels(libexec/"bin/python") if build.with?("custom-kernel")
  end
end
