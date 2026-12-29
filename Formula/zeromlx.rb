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

  option "with-grammar",
         "Install xgrammar for grammar-constrained structured output (requires torch, ~2 GB)"

  depends_on arch: :arm64
  depends_on macos: :sequoia
  depends_on "python@3.11"

  # Keep prebuilt wheel Mach-O rpaths and dylib IDs intact (including libquicksilver.dylib).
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

    venv_py = libexec/"bin/python"
    pip_wheel = buildpath/"pip-26.3.1-py3-none-any.whl"
    cp resource("pip").cached_download, pip_wheel
    system venv_py, "-I", "-m", "pip", "install", "--no-cache-dir", "--no-deps", pip_wheel

    # Use the exact same hash-pinned build and runtime locks as Quickpack (`qpk`).
    # `packages/omlx/qpk-requirements.txt` pins the cp311 Quicksilver MLX wheel
    # (mlx-v0.33.0-qs.1) directly and forbids stock mlx / mlx-metal, so pip never
    # resolves floating dependencies or downloads stock MLX.
    build_reqs = buildpath/"packages/omlx/qpk-build-requirements.txt"
    runtime_reqs = buildpath/"packages/omlx/qpk-requirements.txt"
    odie "missing #{build_reqs}" unless build_reqs.exist?
    odie "missing #{runtime_reqs}" unless runtime_reqs.exist?

    system venv_py, "-I", "-m", "pip", "install",
           "--no-cache-dir", "--require-hashes", "--no-deps", "--only-binary=:all:",
           "-r", build_reqs
    system venv_py, "-I", "-m", "pip", "install",
           "--no-cache-dir", "--require-hashes", "--no-deps",
           "-r", runtime_reqs
    system venv_py, "-I", "-m", "pip", "install",
           "--no-cache-dir", "--no-deps", "--no-build-isolation",
           buildpath

    # Fail closed if Quicksilver MLX (+quicksilver) is not active or stock mlx-metal leaked in.
    system venv_py, "-I", "-c",
           "from omlx.backend_guard import require_quicksilver_backend; " \
           "ver = require_quicksilver_backend(); " \
           "assert '+quicksilver' in ver, ver"

    bin.install_symlink libexec/"bin/0mlx"

    return if build.without?("grammar")

    system venv_py, "-I", "-m", "pip", "install", "--no-cache-dir",
           "xgrammar==0.2.9", "apache-tvm-ffi==0.1.11", "torch==2.15.0"

    site = Utils.safe_popen_read(
      venv_py, "-I", "-c", "import site; print(site.getsitepackages()[0])"
    ).chomp

    ohai "Patching xgrammar macOS arm64 wheel"
    tvmlib = Utils.safe_popen_read(
      venv_py, "-I", "-c",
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

    system venv_py, "-I", "-c", "import xgrammar; print('xgrammar import OK')"
    system venv_py, "-I", "-c",
           "from omlx.backend_guard import require_quicksilver_backend; require_quicksilver_backend()"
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
    system libexec/"bin/python", "-I", "-c",
           "import pathlib, omlx_web; " \
           "assert (pathlib.Path(omlx_web.__file__).parent / 'templates/dashboard.html').is_file()"
    system libexec/"bin/python", "-I", "-c",
           "from omlx.cli import _brew_service_name; assert _brew_service_name() == 'zeromlx'"
  end
end
