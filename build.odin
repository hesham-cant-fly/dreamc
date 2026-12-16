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
// library itself. The static archives are tried first, which is what
// `llvm-config --link-static` names; a distribution that ships only the shared
// library, as Arch does, has no archives to name, and then the shared library is
// linked instead. The installation is found through $LLVM_CONFIG, or through
// llvm-config on PATH. Without one the compiler is still built, without the LLVM
// backend, and --target llvm says so instead of failing at link time.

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

// LlvmQuery is one llvm-config query and what came of it: the command as it was
// run, what it printed, and the status it exited with. A mode that cannot be
// linked reports these, so that the reason is the one llvm-config gave and not a
// guess about what went wrong.
LlvmQuery :: struct {
	command: string,
	output:  string,
	status:  int,
	ran:     bool,
}

// llvm_query runs llvm-config with the arguments and keeps its output and status.
llvm_query :: proc(config: string, args: ..string) -> LlvmQuery {
	file := "/tmp/dreamc-llvm-config.txt"
	command := make([]string, len(args) + 1, context.temp_allocator)
	command[0] = config
	copy(command[1:], args)
	shown := strings.join(command, " ", context.temp_allocator)
	out, open_err := os.open(file, os.O_WRONLY | os.O_CREATE | os.O_TRUNC)
	if open_err != nil {
		return LlvmQuery{command = shown}
	}
	defer os.close(out)
	process, start_err := os.process_start({
		command = command,
		stdout = out,
	})
	if start_err != nil {
		return LlvmQuery{command = shown}
	}
	state, wait_err := os.process_wait(process)
	if wait_err != nil {
		return LlvmQuery{command = shown}
	}
	text, read_err := os.read_entire_file(file, context.temp_allocator)
	if read_err != nil {
		return LlvmQuery{command = shown, status = state.exit_code}
	}
	return LlvmQuery{
		command = shown,
		output = strings.trim_space(string(text)),
		status = state.exit_code,
		ran = state.success,
	}
}

// llvm_queries is the queries of one mode as a slice that outlives this frame, so
// that a caller can report on them after the mode has been given up.
llvm_queries :: proc(queries: ..LlvmQuery) -> []LlvmQuery {
	out := make([]LlvmQuery, len(queries), context.temp_allocator)
	copy(out, queries)
	return out
}

// LLVM_VA_LIST_POINTER_VERSION is the first LLVM that names the va_list
// intrinsics after the type of the argument they take, llvm.va_start.p0 rather
// than llvm.va_start: they were made generic in LLVM 19. The source picks the
// names from this, since LLVM 19 and newer refuse a module that still uses the
// bare ones.
LLVM_VA_LIST_POINTER_VERSION :: 19

// llvm_version_major is the major number of the LLVM that llvm-config reports, and
// -1 when the answer cannot be read. It is the whole of what the backend needs to
// know about the version.
llvm_version_major :: proc(query: LlvmQuery) -> int {
	if !query.ran {
		return -1
	}
	major := 0
	digits := 0
	for character in query.output {
		if character < '0' || character > '9' {
			break
		}
		major = major * 10 + int(character - '0')
		digits += 1
	}
	if digits == 0 {
		return -1
	}
	return major
}

// llvm_link_flags is the flags of a build that links LLVM: the linker flags of the
// mode that worked, the define that tells the source the backend is there, and the
// define that says how this LLVM names the va_list intrinsics, which does not
// depend on how the library was linked.
llvm_link_flags :: proc(out: ^[dynamic]string, config, link_flags: string) {
	append(out, fmt.tprintf("-extra-linker-flags:%s", link_flags))
	append(out, "-define:DREAMC_LLVM=true")
	if llvm_version_major(llvm_query(config, "--version")) >= LLVM_VA_LIST_POINTER_VERSION {
		append(out, "-define:DREAMC_LLVM_VA_PTR=true")
	}
}

// llvm_static_flags is what the linker needs to link the static archives: the
// directory they are in, the archives themselves in dependency order, and the
// system libraries they use. It is empty when the installation has no archives,
// which is the case on a distribution that ships only the shared library.
llvm_static_flags :: proc(config: string) -> (flags: string, queries: []LlvmQuery) {
	library_dir := llvm_query(config, "--libdir")
	libs := llvm_query(config, "--link-static", "--libs")
	system := llvm_query(config, "--link-static", "--system-libs")
	ran := llvm_queries(library_dir, libs, system)
	if !library_dir.ran || !libs.ran || !system.ran {
		return "", ran
	}
	// The static archives have to be searched together, since they refer to each
	// other in both directions. zlib, zstd, tinfo and xml2 are named by their
	// shared objects instead of -l, because their development files, which -l
	// needs, are not installed here.
	return fmt.tprintf(
		"-L%s -Wl,--start-group %s -Wl,--end-group %s -l:libz.a -l:libzstd.so.1 -l:libtinfo.so.6 -l:libxml2.so.2 -lstdc++",
		library_dir.output,
		libs.output,
		without_shared_libraries(system.output),
	), ran
}

// llvm_shared_flags is what the linker needs to link the shared library: where it
// is, its own flags, the library itself, and the system libraries it uses as
// llvm-config names them. The directory is also the runtime search path, so that
// the compiler finds the library without the caller setting LD_LIBRARY_PATH.
llvm_shared_flags :: proc(config: string) -> (flags: string, queries: []LlvmQuery) {
	library_dir := llvm_query(config, "--libdir")
	search := llvm_query(config, "--ldflags")
	libs := llvm_query(config, "--link-shared", "--libs")
	system := llvm_query(config, "--link-shared", "--system-libs")
	ran := llvm_queries(library_dir, search, libs, system)
	if !library_dir.ran || !search.ran || !libs.ran || !system.ran {
		return "", ran
	}
	return fmt.tprintf(
		"-L%s %s %s %s -Wl,-rpath,%s",
		library_dir.output,
		search.output,
		libs.output,
		system.output,
		library_dir.output,
	), ran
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

// llvm_report says what one failed query did, so that the note names the mode, the
// command and the status instead of blaming llvm-config as a whole.
llvm_report :: proc(query: LlvmQuery, mode: string) {
	if query.ran {
		return
	}
	if query.status == 0 {
		fmt.eprintfln("  %s: %s could not be run: llvm-config could not be started, or the output file /tmp/dreamc-llvm-config.txt could not be written", mode, query.command)
		return
	}
	fmt.eprintfln("  %s: %s exited %d", mode, query.command, query.status)
}

// odin_flags is what every odin build of the compiler gets: the LLVM linker
// flags and the define that tells the source whether the backend is there. The
// static archives are tried first and the shared library after them, since a
// distribution that ships only the shared one has no archives to name.
odin_flags :: proc() -> (flags: [dynamic]string, llvm: bool) {
	out := make([dynamic]string, context.temp_allocator)
	config, found := llvm_config()
	if !found {
		fmt.eprintln("note: no llvm-config found: $LLVM_CONFIG and $PATH name no such file, so the compiler is built without the LLVM backend")
		return out, false
	}
	static_flags, static_queries := llvm_static_flags(config)
	if static_flags != "" {
		llvm_link_flags(&out, config, static_flags)
		return out, true
	}
	shared_flags, shared_queries := llvm_shared_flags(config)
	if shared_flags != "" {
		llvm_link_flags(&out, config, shared_flags)
		return out, true
	}
	fmt.eprintfln("note: %s cannot link LLVM, either statically or as a shared library, so the compiler is built without the LLVM backend:", config)
	for query in static_queries {
		llvm_report(query, "static")
	}
	for query in shared_queries {
		llvm_report(query, "shared")
	}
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
