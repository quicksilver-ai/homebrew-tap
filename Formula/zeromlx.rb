# typed: true
# frozen_string_literal: true

class Zeromlx < Formula
  desc "0MLX LLM inference server for Apple Silicon (Quicksilver backend)"
  homepage "https://github.com/quicksilver-ai/omlx"
  url "https://github.com/quicksilver-ai/omlx/archive/fb1a46d6a597d288f6dc938c29f2ce87dbb832b5.tar.gz"
  version "0.8.10"
  sha256 "f3cdce0975bf17fcdb84771e5710d4520c345fb8334fea29664e782c5a86569e"
  license "Apache-2.0"

  head "https://github.com/quicksilver-ai/omlx.git", branch: "main"

  option "with-grammar",
         "Install xgrammar for grammar-constrained structured output " \
         "(resolves xgrammar, apache-tvm-ffi, and torch ~2 GB from PyPI outside the hash-pinned core lock)"

  depends_on arch: :arm64
  depends_on macos: :sequoia
  depends_on "python@3.11"

  # Keep prebuilt wheel Mach-O rpaths and dylib IDs intact (including libquicksilver.dylib).
  preserve_rpath

  # macOS 27's `strip` corrupts dynamic offsets in Mach-O libraries
  # (llvm/llvm-project#203678), and Homebrew's cleaning pass strips rpath
  # fixups and dist-info/RECORD files inside the venv. Keep libexec intact.
  skip_clean "libexec"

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
    if MacOS.full_version < "27.2"
      odie "0MLX with Quicksilver Metal wheels requires macOS 27.2 or newer " \
           "(detected macOS #{MacOS.full_version})."
    end

    launcher = buildpath/"packages/omlx/bin/0mlx"
    odie "missing Quickpack launcher #{launcher}" unless launcher.exist?

    # Single-owner provisioning: delegate venv creation, hash-pinned pip==26.3.1
    # bootstrap, PEP 517 build backends, hash-pinned runtime dependencies (including
    # the cp311 mlx-v0.33.0-qs.1 wheel with --no-build-isolation and
    # SETUPTOOLS_SCM_PRETEND_VERSION_FOR_MLX_LM), and fail-closed Quicksilver guard
    # directly to packages/omlx/bin/0mlx so qpk and Homebrew cannot drift.
    # Point HOME/XDG_CACHE_HOME inside buildpath because Homebrew's build sandbox
    # denies access to the user's real HOME (`sandbox.deny_read_home`).
    brew_home = buildpath/".brew_home"
    brew_home.mkpath
    with_env(
      HOME:             brew_home.to_s,
      XDG_CACHE_HOME:   (brew_home/".cache").to_s,
      ZEROMLX_PYTHON:   (formula_opt_bin("python@3.11")/"python3.11").to_s,
      ZEROMLX_VENV_DIR: libexec.to_s,
    ) do
      system "/bin/sh", launcher, "--version"
    end

    venv_py = libexec/"bin/python"
    site = Utils.safe_popen_read(
      venv_py, "-I", "-c", "import sysconfig; print(sysconfig.get_path('purelib'))"
    ).chomp

    # `packages/omlx/bin/0mlx` builds the venv in `libexec.staging.<pid>` and
    # renames it atomically to `libexec`; rewrite dependency console-script
    # shebangs in `libexec/bin` so scripts like `pip`/`mlx_lm.*` point to `libexec`.
    libexec_variants = [libexec.to_s, libexec.realpath.to_s].uniq.map { |p| Regexp.escape(p) }.join("|")
    staging_prefix = %r{^#!(?:#{libexec_variants})\.staging\.\d+(?=/bin/)}
    (libexec/"bin").children.each do |script|
      next if script.symlink?
      next unless script.file?

      first_line = script.open("rb", &:gets)
      next unless first_line&.start_with?("#!")

      content = script.binread
      updated = content.sub(staging_prefix, "#!#{libexec}")
      next if updated == content

      mode = script.stat.mode
      script.atomic_write(updated)
      script.chmod(mode)
    end

    # Remove the launcher's temporary .pth pointer to buildpath and install the
    # omlx package itself into libexec with --no-deps --no-build-isolation.
    pth_file = Pathname("#{site}/_omlx_qpk_tree.pth")
    rm(pth_file) if pth_file.exist?
    system venv_py, "-I", "-m", "pip", "--isolated", "--no-input", "install",
           "--no-cache-dir", "--no-deps", "--no-build-isolation",
           buildpath

    # Fail closed if Quicksilver MLX (+quicksilver) is not active, mlx-metal leaked in,
    # or omlx resolves outside libexec.
    system venv_py, "-I", "-c",
           "import pathlib, omlx; " \
           "from omlx.backend_guard import require_quicksilver_backend; " \
           "ver = require_quicksilver_backend(); " \
           "assert '+quicksilver' in ver, ver; " \
           "omlx_p = pathlib.Path(omlx.__file__).resolve(); " \
           "assert omlx_p.is_relative_to(pathlib.Path('#{libexec}').resolve()), omlx_p"

    bin.install_symlink libexec/"bin/0mlx"
    normalize_wheel_dylib_ids

    return if build.without?("grammar")

    # Optional --with-grammar resolves xgrammar/apache-tvm-ffi/torch from PyPI
    # outside the hash-pinned core lock, constrained by every already-installed
    # core package version so resolution cannot move any core pin.
    constraints_file = buildpath/"core-constraints.txt"
    system venv_py, "-I", "-c",
           "import importlib.metadata as im, pathlib; " \
           "pins = sorted({f\"{d.metadata['Name']}=={d.version}\" " \
           "for d in im.distributions() if d.metadata and d.metadata.get('Name')}); " \
           "pathlib.Path('#{constraints_file}').write_text('\\n'.join(pins) + '\\n', encoding='utf-8')"
    system venv_py, "-I", "-m", "pip", "--isolated", "--no-input", "install",
           "--no-cache-dir", "-c", constraints_file,
           "xgrammar==0.2.9", "apache-tvm-ffi==0.1.11", "torch==2.15.0"
    system venv_py, "-I", "-m", "pip", "--isolated", "--no-input", "check"
    system venv_py, "-I", "-c",
           "import importlib.metadata as im, pathlib; " \
           "lines = pathlib.Path('#{constraints_file}').read_text().splitlines(); " \
           "want = dict(line.split('==', 1) for line in lines if '==' in line); " \
           "got = {d.metadata['Name']: d.version " \
           "for d in im.distributions() if d.metadata and d.metadata.get('Name')}; " \
           "moved = {k: (v, got.get(k)) for k, v in want.items() if got.get(k) != v}; " \
           "assert not moved, f'core pins moved by --with-grammar: {moved}'"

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
    normalize_wheel_dylib_ids
  end

  def caveats
    <<~EOS
      0MLX has been installed as `0mlx` running on Quicksilver (libquicksilver.dylib)
      with the offline `/admin` web UI, from the same hash-pinned core lock as
      Quickpack (`qpk`).

      Note: The core lock covers LLM/VLM serving and omits optional `[audio]`
      packages (spacy, misaki, en_core_web_sm for Kokoro English TTS) and
      `[cluster]` mDNS discovery (zeroconf).

      Start the server in the foreground:
        0mlx serve --model-dir ~/models

      Or run it as a managed background service (`0mlx start` serves ~/.omlx/models
      until a foreground `0mlx serve --model-dir <path>` has run once):
        0mlx start
    EOS
  end

  # Wheel dylibs packed by delocate carry `/DLC/...` or relative install IDs without
  # Mach-O header room for Homebrew's long absolute Cellar path. Rewrite non-@rpath
  # dylib IDs to `@rpath/<filename>` so `preserve_rpath` keeps them untouched while
  # leaving `@rpath` libraries (including libquicksilver.dylib and mlx) intact.
  def normalize_wheel_dylib_ids
    macho_magics = ["\xCF\xFA\xED\xFE".b, "\xFE\xED\xFA\xCF".b, "\xCA\xFE\xBA\xBE".b, "\xBE\xBA\xFE\xCA".b]
    libexec.find do |path|
      next if path.symlink?
      next unless path.file?

      magic = path.open("rb") { |f| f.read(4) }
      next unless macho_magics.include?(magic)

      hdr = Utils.safe_popen_read("/usr/bin/otool", "-hv", path.to_s)
      next unless hdr.lines.any? { |line| line.split[4] == "DYLIB" }

      id_lines = Utils.safe_popen_read("/usr/bin/otool", "-D", path.to_s).lines.map(&:strip)
      dylib_id = id_lines.find { |line| !line.empty? && !line.end_with?(":") }
      next if dylib_id.nil?
      next if dylib_id.start_with?("@rpath", "/usr/lib/swift/libswift")

      new_id = "@rpath/#{path.basename}"
      path.chmod(path.stat.mode | 0o200) unless path.writable?
      system "/usr/bin/install_name_tool", "-id", new_id, path.to_s
      system "/usr/bin/codesign", "--force", "--sign", "-", path.to_s
    end
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/0mlx --version")
    system libexec/"bin/python", "-I", "-c",
           "from PIL import Image; import cv2, scipy, sounddevice; " \
           "from omlx.backend_guard import require_quicksilver_backend; " \
           "ver = require_quicksilver_backend(); " \
           "assert '+quicksilver' in ver, ver"
    system libexec/"bin/python", "-I", "-c",
           "import pathlib, omlx_web; " \
           "web = pathlib.Path(omlx_web.__file__).parent; " \
           "assert (web / 'templates/dashboard.html').is_file(); " \
           "assert (web / 'THIRD-PARTY-LICENSES.txt').is_file()"
    system libexec/"bin/python", "-I", "-c",
           "from omlx.cli import _brew_service_name; assert _brew_service_name() == 'zeromlx'"
  end
end
