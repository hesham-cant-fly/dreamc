package build

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

BUILD_DIR :: ".build"
SOURCE_DIR :: "source"
TEST_DIRS :: [?]string{"test/unit", "test/integration"}

run :: proc(command: []string) -> bool {
	fmt.println("$", strings.join(command, " ", context.temp_allocator))
	process, start_err := os.process_start({
		command = command,
		stdin = os.stdin,
		stdout = os.stdout,
		stderr = os.stderr,
	})
	if start_err != nil {
		fmt.eprintln("failed to start:", command[0], start_err)
		return false
	}
	state, wait_err := os.process_wait(process)
	if wait_err != nil {
		fmt.eprintln("failed to wait:", command[0], wait_err)
		return false
	}
	return state.success
}

has_odin_files :: proc(path: string) -> bool {
	entries, err := os.read_directory_by_path(path, -1, context.temp_allocator)
	if err != nil {
		return false
	}
	for entry in entries {
		if strings.has_suffix(entry.name, ".odin") {
			return true
		}
	}
	return false
}


// ---------------------------------------------------------------------------
// LLVM
// ---------------------------------------------------------------------------
//
// The LLVM backend is part of the compiler, so the compiler links the LLVM
// library itself: statically, through the static archives of an LLVM
// installation, which is what `llvm-config --link-static` names. The
// installation is found through $LLVM_CONFIG, or through llvm-config on PATH.
// Without one the compiler is still built, without the LLVM backend, and
// --target llvm says so instead of failing at link time.

// llvm_config is the path of llvm-config, when there is one.
llvm_config :: proc() -> (path: string, ok: bool) {
	if configured := os.get_env("LLVM_CONFIG", context.temp_allocator); configured != "" {
		return configured, os.exists(configured)
	}
	search_path := os.get_env("PATH", context.temp_allocator)
	for directory in strings.split(search_path, ":", context.temp_allocator) {
		candidate := fmt.tprintf("%s/llvm-config", directory)
		if os.exists(candidate) {
			return candidate, true
		}
	}
	return "", false
}

// llvm_output runs llvm-config with the arguments and returns what it printed.
llvm_output :: proc(config: string, args: ..string) -> (output: string, ok: bool) {
	file := "/tmp/dreamc-llvm-config.txt"
	command := make([]string, len(args) + 1, context.temp_allocator)
	command[0] = config
	copy(command[1:], args)
	out, open_err := os.open(file, os.O_WRONLY | os.O_CREATE | os.O_TRUNC)
	if open_err != nil {
		return "", false
	}
	defer os.close(out)
	process, start_err := os.process_start({
		command = command,
		stdout = out,
	})
	if start_err != nil {
		return "", false
	}
	state, wait_err := os.process_wait(process)
	if wait_err != nil || !state.success {
		return "", false
	}
	text, read_err := os.read_entire_file(file, context.temp_allocator)
	if read_err != nil {
		return "", false
	}
	return strings.trim_space(string(text)), true
}

// llvm_flags is what the linker needs to link the LLVM library statically: the
// directory of the static archives, the archives themselves in dependency
// order, and the system libraries they use.
llvm_flags :: proc() -> (flags: string, ok: bool) {
	config, found := llvm_config()
	if !found {
		return "", false
	}
	library_dir, has_dir := llvm_output(config, "--libdir")
	libs, has_libs := llvm_output(config, "--link-static", "--libs")
	system, has_system := llvm_output(config, "--link-static", "--system-libs")
	if !has_dir || !has_libs || !has_system {
		return "", false
	}
	// The static archives have to be searched together, since they refer to each
	// other in both directions. zlib, zstd, tinfo and xml2 are named by their
	// shared objects instead of -l, because their development files, which -l
	// needs, are not installed here.
	return fmt.tprintf(
		"-L%s -Wl,--start-group %s -Wl,--end-group %s -l:libz.a -l:libzstd.so.1 -l:libtinfo.so.6 -l:libxml2.so.2 -lstdc++",
		library_dir,
		libs,
		without_shared_libraries(system),
	), true
}

// without_shared_libraries drops the libraries whose static archives are not
// installed, so that they are not asked for twice: the caller names them the way
// it can find them.
without_shared_libraries :: proc(libs: string) -> string {
	out := strings.builder_make(context.temp_allocator)
	for lib in strings.split(libs, " ", context.temp_allocator) {
		if lib == "-lzstd" || lib == "-ltinfo" || lib == "-lxml2" || lib == "-lz" {
			continue
		}
		if strings.builder_len(out) > 0 {
			strings.write_byte(&out, ' ')
		}
		strings.write_string(&out, lib)
	}
	return strings.to_string(out)
}

// with_flags is a command with the extra flags after it.
with_flags :: proc(command: []string, flags: []string) -> []string {
	out := make([]string, len(command) + len(flags), context.temp_allocator)
	copy(out, command)
	copy(out[len(command):], flags)
	return out
}

// odin_flags is what every odin build of the compiler gets: the LLVM linker
// flags and the define that tells the source whether the backend is there.
odin_flags :: proc() -> (flags: [dynamic]string, llvm: bool) {
	out := make([dynamic]string, context.temp_allocator)
	link_flags, linked := llvm_flags()
	if linked {
		append(&out, fmt.tprintf("-extra-linker-flags:%s", link_flags))
		append(&out, "-define:DREAMC_LLVM=true")
		return out, true
	}
	fmt.eprintln("note: no llvm-config found, building without the LLVM backend")
	return out, false
}

build_debug :: proc() -> bool {
	os.make_directory_all(BUILD_DIR + "/debug")
	flags, _ := odin_flags()
	command := []string{"odin", "build", SOURCE_DIR, "-debug", "-out:" + BUILD_DIR + "/debug/dreamc"}
	return run(with_flags(command, flags[:]))
}

build_release :: proc() -> bool {
	os.make_directory_all(BUILD_DIR + "/release")
	flags, _ := odin_flags()
	command := []string{"odin", "build", SOURCE_DIR, "-o:speed", "-out:" + BUILD_DIR + "/release/dreamc"}
	return run(with_flags(command, flags[:]))
}

run_tests :: proc() -> bool {
	ok := true
	for dir in TEST_DIRS {
		if !has_odin_files(dir) {
			fmt.println("skipping", dir, "(no .odin files)")
			continue
		}
		name, _ := strings.replace_all(dir, "/", "_", context.temp_allocator)
		out := fmt.tprintf("-out:%s/%s", BUILD_DIR, name)
		flags, _ := odin_flags()
		command := []string{"odin", "test", dir, out, "-collection:dreamc=" + SOURCE_DIR}
		if !run(with_flags(command, flags[:])) {
			ok = false
		}
	}
	return ok
}

usage :: proc() {
	fmt.println("usage: odin run build.odin -file -- <command>")
	fmt.println("commands:")
	fmt.println("\tdebug     build the debug compiler")
	fmt.println("\trelease   build the release compiler")
	fmt.println("\ttest      run unit and integration tests")
	fmt.println("\tall       debug, release, then tests")
}

main :: proc() {
	if len(os.args) < 2 {
		usage()
		os.exit(1)
	}

	ok: bool
	switch os.args[1] {
	case "debug":
		ok = build_debug()
	case "release":
		ok = build_release()
	case "test":
		ok = run_tests()
	case "all":
		ok = build_debug() && build_release() && run_tests()
	case:
		usage()
		os.exit(1)
	}

	if !ok {
		os.exit(1)
	}
}
