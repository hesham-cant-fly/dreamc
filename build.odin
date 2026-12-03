package build

import "core:fmt"
import "core:os"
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

build_debug :: proc() -> bool {
	os.make_directory_all(BUILD_DIR + "/debug")
	return run({"odin", "build", SOURCE_DIR, "-debug", "-out:" + BUILD_DIR + "/debug/dreamc"})
}

build_release :: proc() -> bool {
	os.make_directory_all(BUILD_DIR + "/release")
	return run({"odin", "build", SOURCE_DIR, "-o:speed", "-out:" + BUILD_DIR + "/release/dreamc"})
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
		if !run({"odin", "test", dir, out, "-collection:dreamc=" + SOURCE_DIR}) {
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
