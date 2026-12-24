#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# What is left out of the sanitized build has to be a suite the job does not
# run and nothing else: a helper left out stops the build, but a suite left
# out is a test that did not run.
sanitized_sources="$repository_root/Scripts/sanitized-sources.sh"
sources_tests="$work/sanitized/SomeTests"
sources_config="$work/sanitized/out/sanitized.xcconfig"
mkdir -p "$sources_tests/Deep"
cat > "$sources_tests/KeptTests.swift" <<'FIXTURE'
@Suite("A kept suite")
struct KeptTests {
    @Test func one() { _ = Stub() }
}

private struct Stub {}
FIXTURE
cat > "$sources_tests/KeptTests+More.swift" <<'FIXTURE'
extension KeptTests {
    // Nothing like NamedTests.
    @Test func two() { _ = "\(SharedStub())" }
}
FIXTURE
# Suites nobody named that stay whole: one for the stub a kept suite uses, and
# one for the type nested in it that the stub uses.
cat > "$sources_tests/StubbedTests.swift" <<'FIXTURE'
final class SharedStub { let rig = RigTests.Sandbox() }

@Suite struct StubbedTests {
    @Test func one() {}
}
FIXTURE
cat > "$sources_tests/StubbedTests+More.swift" <<'FIXTURE'
extension StubbedTests {
    @Test func two() {}
}
FIXTURE
cat > "$sources_tests/RigTests.swift" <<'FIXTURE'
@Suite struct RigTests {
    @Test func one() {}
}
FIXTURE
cat > "$sources_tests/RigTests+Sandbox.swift" <<'FIXTURE'
extension RigTests {
    struct Sandbox {}
}
FIXTURE
cat > "$sources_tests/Deep/OtherTests.swift" <<'FIXTURE'
// struct KeptTests, named in a comment
@Suite(
    "Another",
    .serialized
)
@MainActor
final class OtherTests {
    @Test func one() {}
}

private struct Stub {}
FIXTURE
cat > "$sources_tests/Deep/OtherTests+Helpers.swift" <<'FIXTURE'
extension OtherTests {
    func helper() {}
}
FIXTURE
# A suite by its @Test alone, as Swift Testing lets one be.
cat > "$sources_tests/PlainTests.swift" <<'FIXTURE'
struct PlainTests {
    @Test func one() {}
}
FIXTURE
# Its name on the kept list is only talk.
cat > "$sources_tests/NamedTests.swift" <<'FIXTURE'
@Suite("unlike struct KeptTests")
struct NamedTests {
    @Test func one() {}
}
FIXTURE
echo 'enum Umbrella {}' > "$sources_tests/Umbrella.swift"
cat > "$sources_tests/NestedTests.swift" <<'FIXTURE'
extension Umbrella {
    @Suite struct NestedTests {
        @Test func one() {}
    }
}
FIXTURE
cat > "$sources_tests/NestedTests+More.swift" <<'FIXTURE'
extension Umbrella.NestedTests {
    @Test func two() {}
}
FIXTURE
# Helpers, one of which only talks about a suite.
cat > "$sources_tests/Helper.swift" <<'FIXTURE'
/// Shared by `OtherTests`, whose every @Test uses it.
struct Helper {}
extension String { var shouted: String { uppercased() } }
FIXTURE

left_out() {
    sed -n 's/^SANITIZED_LEAVES_OUT_SomeTests = *//p' "$sources_config" | tr ' ' '\n' | LC_ALL=C sort | tr '\n' ' '
}

run_script "sanitized-sources leaves out the files of the suites not named, but for what a kept one uses" \
    "$sanitized_sources" --xcconfig "$sources_config" --tests "$sources_tests" KeptTests Umbrella
if expect_status 0 \
    && expect_contains "$(cat "$sources_config")" \
        'EXCLUDED_SOURCE_FILE_NAMES = $(inherited) $(SANITIZED_LEAVES_OUT_$(TARGET_NAME))' "the settings" \
    && expect_contains "$output" "Compiling 10 of the 14 files" "the summary"; then
    if [[ "$(left_out)" == "*/SomeTests/Deep/OtherTests+Helpers.swift */SomeTests/Deep/OtherTests.swift */SomeTests/NamedTests.swift */SomeTests/PlainTests.swift " ]]; then
        pass
    else
        fail "left out something else" "$(left_out)"
    fi
fi

run_script "sanitized-sources leaves an enclosing type's nested suites out whole" \
    "$sanitized_sources" --xcconfig "$sources_config" --tests "$sources_tests" KeptTests OtherTests PlainTests NamedTests
if expect_status 0; then
    if [[ "$(left_out)" == "*/SomeTests/NestedTests+More.swift */SomeTests/NestedTests.swift */SomeTests/Umbrella.swift " ]]; then
        pass
    else
        fail "left out something else" "$(left_out)"
    fi
fi

rm -f "$sources_config"
run_script "sanitized-sources refuses a suite no file declares" \
    "$sanitized_sources" --xcconfig "$sources_config" --tests "$sources_tests" KeptTests NestedTests Helper
if expect_status 1 \
    && expect_contains "$output" "NestedTests is on the sanitized list" "the error" \
    && expect_contains "$output" "Helper is on the sanitized list" "the error" \
    && expect_absent "$output" "KeptTests" "the error" \
    && [[ ! -e "$sources_config" ]]; then
    pass
fi

run_script "sanitized-sources refuses a call with no suite" \
    "$sanitized_sources" --xcconfig "$sources_config"
if expect_status 2; then
    pass
fi
