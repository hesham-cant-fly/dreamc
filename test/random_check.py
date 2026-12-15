#!/usr/bin/env python3
"""Check the generated programs against gcc on both backends.

For each seed the program is generated, built with gcc, and built with dreamc for
each target; the three exit codes have to agree. test/random_seeds.txt keeps the
seeds that have been checked and the exit code gcc gives each one, so a seed that
once failed stays a test and a change that breaks it shows up here.

Usage:
  random_check.py --seeds 1-80          check the seeds in that range
  random_check.py --record --seeds 1-80 check and write the results to the list
  random_check.py --recorded            check only the seeds in the list
  random_check.py --recorded --seeds 1-1000   the recorded seeds inside a range
  random_check.py --record --jobs 8 --seeds 1-800   eight seeds at a time
"""

import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DREAMC = os.path.join(ROOT, ".build", "debug", "dreamc")
WORK = "/tmp/dreamc-random"
SEEDS_FILE = os.path.join(HERE, "random_seeds.txt")


def run(command):
    return subprocess.run(command, shell=True, capture_output=True, text=True)


def program(seed):
    result = run("python3 %s --seed %d" % (os.path.join(HERE, "random_programs.py"), seed))
    if result.returncode != 0:
        raise SystemExit("seed %d: the generator failed: %s" % (seed, result.stderr))
    return result.stdout


def check(seed):
    """The three exit codes for one seed, or an error string."""
    os.makedirs(WORK, exist_ok=True)
    source = os.path.join(WORK, "p%d.c" % seed)
    with open(source, "w") as file:
        file.write(program(seed))
    codes = {}
    built = run("gcc -std=c99 -w -o %s/p%d.g %s" % (WORK, seed, source))
    if built.returncode != 0:
        return "seed %d: gcc would not build it:\n%s" % (seed, built.stderr)
    codes["gcc"] = run("%s/p%d.g" % (WORK, seed)).returncode
    for target in ("x86_64-linux", "llvm"):
        binary = "%s/p%d.%s" % (WORK, seed, target)
        if os.path.exists(binary):
            os.remove(binary)
        built = run("%s --target %s -o %s %s" % (DREAMC, target, binary, source))
        if built.returncode != 0:
            return "seed %d: %s would not build it:\n%s" % (seed, target, built.stderr)
        codes[target] = run(binary).returncode
    if len(set(codes.values())) != 1:
        return "seed %d: gcc=%d x86=%d llvm=%d" % (seed, codes["gcc"], codes["x86_64-linux"], codes["llvm"])
    return codes["gcc"]


def parse_range(text):
    seeds = []
    for part in text.split(","):
        if "-" in part:
            first, last = part.split("-")
            seeds.extend(range(int(first), int(last) + 1))
        else:
            seeds.append(int(part))
    return seeds


def read_seeds():
    seeds = {}
    if not os.path.exists(SEEDS_FILE):
        return seeds
    with open(SEEDS_FILE) as file:
        for line in file:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            seed, code = line.split()
            seeds[int(seed)] = int(code)
    return seeds


def write_seeds(seeds):
    with open(SEEDS_FILE, "w") as file:
        file.write("# Seeds checked by random_check.py, with the exit code gcc gives each one.\n")
        file.write("# A seed that once failed stays here, so a regression shows up.\n")
        for seed in sorted(seeds):
            file.write("%d %d\n" % (seed, seeds[seed]))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--seeds")
    parser.add_argument("--recorded", action="store_true")
    parser.add_argument("--record", action="store_true")
    parser.add_argument("--jobs", type=int, default=1, help="how many seeds to check at once")
    arguments = parser.parse_args()
    known = read_seeds()
    if arguments.recorded:
        seeds = sorted(known)
        # A range may be given as well, which checks the recorded seeds inside it:
        # the whole list takes more than one sitting.
        if arguments.seeds:
            wanted = set(parse_range(arguments.seeds))
            seeds = [seed for seed in seeds if seed in wanted]
    else:
        seeds = parse_range(arguments.seeds or "1-20")
    failures = 0
    # Each seed has its own files, so several can be checked at once; only the
    # writing of the list has to wait for all of them.
    if arguments.jobs > 1 and len(seeds) > 1:
        from concurrent.futures import ThreadPoolExecutor
        with ThreadPoolExecutor(max_workers=arguments.jobs) as pool:
            results = list(pool.map(check, seeds))
    else:
        results = [check(seed) for seed in seeds]
    for seed, result in zip(seeds, results):
        if isinstance(result, str):
            print(result)
            failures += 1
            continue
        if arguments.record:
            # The answer is written down again every time: the generator's output
            # changes when it is widened, and the code from the old program would
            # then describe a program that no longer exists.
            known[seed] = result
    if arguments.record:
        write_seeds(known)
    if failures:
        print("%d of %d seeds failed" % (failures, len(seeds)))
        sys.exit(1)
    print("%d seeds agree with gcc on both targets" % len(seeds))


if __name__ == "__main__":
    main()
