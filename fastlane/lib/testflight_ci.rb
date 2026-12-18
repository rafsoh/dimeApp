# frozen_string_literal: true

require "fileutils"
require "tmpdir"

# Pure helpers for the TestFlight lane and the GitHub Actions gate.
# No fastlane, no network, and nothing here prints key material.
module TestflightCI
  APP_IDENTIFIER = "com.rafaelsoh.dime"
  TEAM_ID = "5UNNTHMF44"
  BUNDLE_IDS = [
    "com.rafaelsoh.dime",
    "com.rafaelsoh.dime.ExpenditureWidget",
    "com.rafaelsoh.dime.BudgetIntent",
    "com.rafaelsoh.dime.BudgetIntentUI"
  ].freeze

  # Versions Apple will not accept another build for. The upload itself is still
  # checked for the two messages scripts/testflight.sh handles; this list only
  # avoids archiving a version that is already approved or released.
  CLOSED_STATES = %w[
    READY_FOR_SALE
    READY_FOR_DISTRIBUTION
    PROCESSING_FOR_DISTRIBUTION
    PROCESSING_FOR_APP_STORE
    PENDING_DEVELOPER_RELEASE
    PENDING_APPLE_RELEASE
    PREORDER_READY_FOR_SALE
    REMOVED_FROM_SALE
    DEVELOPER_REMOVED_FROM_SALE
    REPLACED_WITH_NEW_VERSION
  ].freeze

  class VersionClosed < StandardError; end
  class BuildTaken < StandardError; end

  module_function

  def closed_state?(state)
    CLOSED_STATES.include?(state.to_s)
  end

  # App Store versions are one, two, or three numeric components. Dime's
  # catalog includes a released version of "2".
  def version_parts(version)
    parts = version.to_s.split(".")
    unless parts.length.between?(1, 3) && parts.all? { |part| part.match?(/\A\d+\z/) }
      raise ArgumentError, "Marketing version must look like 2, 3.1, or 3.1.1 (got #{version.inspect})"
    end
    parts.map(&:to_i)
  end

  def compare_versions(left, right)
    left_parts = version_parts(left)
    right_parts = version_parts(right)
    length = [left_parts.length, right_parts.length].max
    left_parts += [0] * (length - left_parts.length)
    right_parts += [0] * (length - right_parts.length)
    left_parts <=> right_parts
  end

  def next_patch_version(version)
    parts = version_parts(version)
    parts[-1] += 1
    parts.join(".")
  end

  # versions is [[version_string, app_store_state], ...] or nil when App Store
  # Connect could not be listed. nil keeps the project version and lets the
  # upload retry if Apple says that version is closed.
  def choose_marketing_version(project_version, versions)
    version_parts(project_version)
    return project_version if versions.nil?

    latest_released = versions
      .select { |_version, state| closed_state?(state) }
      .map(&:first)
      .max { |left, right| compare_versions(left, right) }

    version = project_version
    if latest_released && compare_versions(version, latest_released) <= 0
      version = next_patch_version(latest_released)
    end

    5.times do
      state = versions.find { |candidate, _state| candidate == version }&.last
      return version unless closed_state?(state)
      version = next_patch_version(version)
    end

    raise VersionClosed, "No open App Store version within 5 patch bumps of #{project_version}. Raise MARKETING_VERSION in app/dime.xcodeproj."
  end

  # One higher than TestFlight, and one higher than the committed build when
  # this is still that marketing version. A new patch starts from TestFlight
  # (build 1 when nothing has been uploaded).
  def next_build_number(latest_uploaded:, committed:, same_version:)
    latest = Integer(latest_uploaded)
    floor = same_version ? Integer(committed) : 0
    raise ArgumentError, "build numbers must be zero or positive" if latest.negative? || floor.negative?
    [latest, floor].max + 1
  end

  # scripts/testflight.sh merges a pull request titled "Bump 3.1.1 to build 4"
  # from branch build/3.1.1-4. A merge commit carries the title on the first
  # body line and the branch in the subject. Squash puts the title in the subject.
  def skip_testflight_push?(subject, body)
    lines = [subject.to_s.strip]
    first_body = body.to_s.each_line.map(&:strip).find { |line| !line.empty? }
    lines << first_body if first_body
    lines.any? do |line|
      line.match?(/\ABump \d+\.\d+(?:\.\d+)?\b/) ||
        line.match?(%r{\bbuild/\d+\.\d+(?:\.\d+)?-\d+\b})
    end
  end

  def failure_kind(log)
    text = log.to_s
    if text.match?(/closed for new build submissions/i) ||
        text.match?(/must contain a higher version than that of the previously approved version/i)
      return :version_closed
    end
    if text.match?(/redundant binary upload/i) ||
        text.match?(/must be higher than the previously uploaded version/i) ||
        text.match?(/build number .+ has already been used/i)
      return :build_taken
    end
    :other
  end

  # Automatic signing with an API key can name a provisioning profile it has just
  # made before the file reaches ~/Library/.../Provisioning Profiles, when several
  # targets sign at once. The Watch app and its complication made this common.
  # The profile is on disk by the next try, so the archive is run again.
  def missing_profile?(log)
    log.to_s.match?(/Build input file cannot be found: '[^']*\.mobileprovision'/)
  end

  def cloud_signing_denied?(log)
    log.to_s.match?(/Cloud signing permission error|cloud-managed distribution certificates/i)
  end

  # Xcode automatic signing on an empty CI keychain creates
  # "Apple Development: Created via API" until the team hits Apple's cap.
  def certificate_limit_reached?(log)
    log.to_s.match?(/maximum number of certificates/i)
  end

  # Printed by the TestFlight lane when certificate_limit_reached? is true.
  # Names the fix only. Never include key material, a .p12, or a password.
  def certificate_limit_message
    <<~TEXT.chomp
      Apple refused a new certificate because team #{TEAM_ID} has reached the maximum number of certificates.
      TestFlight CI creates an "Apple Development: Created via API" certificate when the runner keychain has no Development identity.

      Revoke those CI certificates, then add the existing development certificate as repository secrets:
      1. In the Apple Developer portal, open Certificates for team #{TEAM_ID} and revoke every certificate named "Apple Development: Created via API". Leave "Apple Development: Rafael Soh" in place.
      2. On the Mac that holds that certificate: Keychain Access > My Certificates > Apple Development: Rafael Soh > Export, as a .p12.
      3. Base64-encode the .p12 and set DEV_CERT_P12_BASE64 and DEV_CERT_PASSWORD. The commands are in the TestFlight section of README.md.
      4. Run the TestFlight workflow again. It imports the .p12 into a temporary keychain so Xcode reuses that identity.
    TEXT
  end

  def failure_summary(log)
    lines = log.to_s.lines
    picked = lines.select do |line|
      line.match?(/error:|EXPORT FAILED|ARCHIVE FAILED|closed for new build|previously approved version|Redundant Binary|already been used|Cloud signing|maximum number of certificates/i)
    end
    picked = lines.last(30) if picked.empty?
    picked.last(40).join
  end

  def redact(text, secrets)
    redacted = text.to_s.dup
    Array(secrets).each do |secret|
      next if secret.nil?
      secret.to_s.each_line do |line|
        token = line.strip
        next if token.length < 12
        redacted = redacted.gsub(token, "[redacted]")
      end
    end
    redacted
  end

  # ASC_KEY_P8 is the .p8 file itself: PEM text, including the BEGIN line.
  def decode_asc_p8(material)
    raise ArgumentError, "ASC_KEY_P8 is empty. Set it to the .p8 file's PEM text." if material.nil? || material.strip.empty?

    pem = material.strip
    unless pem.include?("-----BEGIN PRIVATE KEY-----")
      raise ArgumentError, "ASC_KEY_P8 must be the .p8 PEM text, starting with -----BEGIN PRIVATE KEY-----."
    end
    pem.end_with?("\n") ? pem : "#{pem}\n"
  end

  # Prefers the local AuthKey file scripts/testflight.sh already uses.
  # On CI, writes ASC_KEY_P8 into directory/asc-private-keys with mode 0600.
  # Returns [absolute_path, pem_or_nil]. The PEM is returned only when it was
  # taken from the environment, so the caller can redact it from build logs.
  def materialize_api_key(key_id:, directory: nil, pem: nil, local_path: :default)
    raise ArgumentError, "ASC_KEY_ID must be alphanumeric" unless key_id.to_s.match?(/\A[A-Za-z0-9]+\z/)

    local = if local_path == :default
      File.expand_path("~/.appstoreconnect/private_keys/AuthKey_#{key_id}.p8")
    else
      local_path
    end
    return [local, nil] if local && File.file?(local)

    decoded = decode_asc_p8(pem.nil? ? ENV["ASC_KEY_P8"] : pem)
    parent = directory.to_s.empty? ? Dir.mktmpdir("asc-key") : directory
    key_dir = File.join(parent, "asc-private-keys")
    FileUtils.mkdir_p(key_dir)
    File.chmod(0o700, key_dir)
    path = File.join(key_dir, "AuthKey_#{key_id}.p8")
    File.write(path, decoded)
    File.chmod(0o600, path)
    [path, decoded]
  end

  def read_marketing_version(contents)
    values = contents.scan(/^[ \t]*MARKETING_VERSION = ([^;\n]+);/).flatten.map(&:strip).uniq
    raise ArgumentError, "MARKETING_VERSION is missing from the Xcode project" if values.empty?
    raise ArgumentError, "MARKETING_VERSION differs across targets: #{values.join(', ')}" if values.length > 1
    version_parts(values.first)
    values.first
  end

  def read_build_number(contents)
    values = contents.scan(/^[ \t]*CURRENT_PROJECT_VERSION = (\d+);/).flatten.uniq
    raise ArgumentError, "CURRENT_PROJECT_VERSION is missing from the Xcode project" if values.empty?
    raise ArgumentError, "CURRENT_PROJECT_VERSION differs across targets: #{values.join(', ')}" if values.length > 1
    Integer(values.first)
  end

  def patch_project_version(contents, marketing_version:, build_number:)
    version_parts(marketing_version)
    build = Integer(build_number)
    raise ArgumentError, "build number must be positive" unless build.positive?

    updated = contents.gsub(/^([ \t]*CURRENT_PROJECT_VERSION = )\d+;/, "\\1#{build};")
    updated.gsub(/^([ \t]*MARKETING_VERSION = )[^;\n]+;/, "\\1#{marketing_version};")
  end

  def export_options_plist(team_id: TEAM_ID)
    raise ArgumentError, "team id must be alphanumeric" unless team_id.match?(/\A[A-Z0-9]+\z/)

    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
      \t<key>destination</key>
      \t<string>upload</string>
      \t<key>manageAppVersionAndBuildNumber</key>
      \t<false/>
      \t<key>method</key>
      \t<string>app-store-connect</string>
      \t<key>signingStyle</key>
      \t<string>automatic</string>
      \t<key>teamID</key>
      \t<string>#{team_id}</string>
      \t<key>uploadSymbols</key>
      \t<true/>
      </dict>
      </plist>
    XML
  end
end

if File.expand_path($PROGRAM_NAME) == File.expand_path(__FILE__)
  def assert_eq(actual, expected, label)
    raise "#{label}: expected #{expected.inspect}, got #{actual.inspect}" unless actual == expected
  end

  assert_eq(TestflightCI.next_patch_version("3.1.1"), "3.1.2", "patch")
  assert_eq(TestflightCI.next_patch_version("3.1"), "3.2", "two-part patch")
  assert_eq(TestflightCI.compare_versions("3.1.1", "3.2.0"), -1, "compare")
  assert_eq(TestflightCI.compare_versions("3.10.0", "3.2.0"), 1, "compare numeric")

  assert_eq(
    TestflightCI.choose_marketing_version("3.1.1", [["3.1.1", "PREPARE_FOR_SUBMISSION"]]),
    "3.1.1",
    "open version"
  )
  assert_eq(
    TestflightCI.choose_marketing_version("3.1.1", [["3.1.1", "READY_FOR_SALE"]]),
    "3.1.2",
    "released version"
  )
  assert_eq(
    TestflightCI.choose_marketing_version("3.1.1", [["3.2.0", "READY_FOR_SALE"]]),
    "3.2.1",
    "project version behind the live version"
  )
  assert_eq(
    TestflightCI.choose_marketing_version(
      "3.1.1",
      [["3.1.0", "READY_FOR_SALE"], ["3.1.1", "PREPARE_FOR_SUBMISSION"]]
    ),
    "3.1.1",
    "editable version above the live one"
  )
  assert_eq(TestflightCI.choose_marketing_version("3.1.1", nil), "3.1.1", "unknown catalog")
  assert_eq(
    TestflightCI.choose_marketing_version(
      "3.1.1",
      [["2", "READY_FOR_SALE"], ["3.1.1", "PREPARE_FOR_SUBMISSION"]]
    ),
    "3.1.1",
    "one-component released version stays behind 3.1.1"
  )
  assert_eq(TestflightCI.next_patch_version("2"), "3", "one-component patch")

  assert_eq(
    TestflightCI.next_build_number(latest_uploaded: 4, committed: 4, same_version: true),
    5,
    "next build"
  )
  assert_eq(
    TestflightCI.next_build_number(latest_uploaded: 8, committed: 4, same_version: true),
    9,
    "testflight ahead of git"
  )
  assert_eq(
    TestflightCI.next_build_number(latest_uploaded: 0, committed: 4, same_version: false),
    1,
    "new marketing version starts at 1"
  )
  assert_eq(
    TestflightCI.next_build_number(latest_uploaded: 2, committed: 4, same_version: false),
    3,
    "new marketing version keeps testflight's sequence"
  )

  assert_eq(
    TestflightCI.skip_testflight_push?(
      "Merge pull request #225 from rafsoh/build/3.1.1-4",
      "Bump 3.1.1 to build 4\n"
    ),
    true,
    "merge commit from testflight.sh"
  )
  assert_eq(TestflightCI.skip_testflight_push?("Bump 3.1.1 to build 4", ""), true, "squash bump")
  assert_eq(
    TestflightCI.skip_testflight_push?(
      "Merge pull request #226 from rafsoh/claude/ecstatic-cray-jh62ri",
      "Back up after changes at most once an hour\n"
    ),
    false,
    "feature merge"
  )
  assert_eq(TestflightCI.skip_testflight_push?("Bump deployment target", ""), false, "unrelated bump title")

  assert_eq(
    TestflightCI.failure_kind("The train version '3.1.1' is closed for new build submissions"),
    :version_closed,
    "closed train"
  )
  assert_eq(
    TestflightCI.failure_kind("must contain a higher version than that of the previously approved version"),
    :version_closed,
    "approved version"
  )
  assert_eq(TestflightCI.failure_kind("Redundant Binary Upload"), :build_taken, "redundant")
  assert_eq(TestflightCI.failure_kind("error: Signing failed"), :other, "other failure")
  assert_eq(
    TestflightCI.failure_kind("The maximum number of certificates has been reached"),
    :other,
    "certificate cap is not retried"
  )
  assert_eq(TestflightCI.cloud_signing_denied?("error: exportArchive Cloud signing permission error"), true, "cloud signing")
  assert_eq(
    TestflightCI.certificate_limit_reached?("error: You have reached the maximum number of certificates allowed."),
    true,
    "certificate cap"
  )
  assert_eq(
    TestflightCI.certificate_limit_reached?("Maximum number of certificates generated"),
    true,
    "certificate cap generated"
  )
  assert_eq(TestflightCI.certificate_limit_reached?("error: Signing failed"), false, "other signing failure")
  certificate_help = TestflightCI.certificate_limit_message
  [
    "5UNNTHMF44",
    "Apple Development: Created via API",
    "revoke",
    "Apple Development: Rafael Soh",
    "Keychain Access > My Certificates > Apple Development: Rafael Soh > Export",
    "DEV_CERT_P12_BASE64",
    "DEV_CERT_PASSWORD",
    "README.md"
  ].each do |needle|
    raise "certificate help missing #{needle}" unless certificate_help.include?(needle)
  end
  raise "certificate help includes key material" if certificate_help.match?(/BEGIN |PRIVATE KEY/i)
  cap_summary = TestflightCI.failure_summary("note\nThe maximum number of certificates has been reached\n")
  raise "summary dropped the certificate cap" unless cap_summary.downcase.include?("maximum number of certificates")

  pem = "-----BEGIN PRIVATE KEY-----\ndGVzdGtleW1hdGVyaWFsMTIz\n-----END PRIVATE KEY-----\n"
  assert_eq(TestflightCI.decode_asc_p8(pem), pem, "raw pem")
  assert_eq(TestflightCI.decode_asc_p8(pem.strip), pem, "pem without trailing newline")
  begin
    TestflightCI.decode_asc_p8("bm90IGEga2V5")
    raise "non-pem key material should have failed"
  rescue ArgumentError => e
    raise "error echoed the secret" if e.message.include?("bm90IGEga2V5")
  end

  redacted = TestflightCI.redact("token dGVzdGtleW1hdGVyaWFsMTIz end", [pem])
  raise "redaction missed the key body" if redacted.include?("dGVzdGtleW1hdGVyaWFsMTIz")

  project = <<~PROJECT
    \t\t\t\tCURRENT_PROJECT_VERSION = 4;
    \t\t\t\tMARKETING_VERSION = 3.1.1;
    \t\t\t\tCURRENT_PROJECT_VERSION = 4;
    \t\t\t\tMARKETING_VERSION = 3.1.1;
  PROJECT
  assert_eq(TestflightCI.read_marketing_version(project), "3.1.1", "read version")
  assert_eq(TestflightCI.read_build_number(project), 4, "read build")
  patched = TestflightCI.patch_project_version(project, marketing_version: "3.1.2", build_number: 1)
  assert_eq(TestflightCI.read_marketing_version(patched), "3.1.2", "patched version")
  assert_eq(TestflightCI.read_build_number(patched), 1, "patched build")

  plist = TestflightCI.export_options_plist
  %w[app-store-connect automatic 5UNNTHMF44 upload].each do |needle|
    raise "plist missing #{needle}" unless plist.include?(needle)
  end
  raise "plist should keep Apple from renumbering the upload" unless plist.include?("<false/>")

  Dir.mktmpdir do |dir|
    path, returned = TestflightCI.materialize_api_key(key_id: "ABC123", directory: dir, pem: pem, local_path: nil)
    raise "key file missing" unless File.file?(path)
    raise "key file mode is #{format('%o', File.stat(path).mode)}" unless (File.stat(path).mode & 0o777) == 0o600
    assert_eq(File.read(path), pem, "written pem")
    assert_eq(returned, pem, "returned pem")
    existing, none = TestflightCI.materialize_api_key(key_id: "ABC123", directory: dir, pem: pem, local_path: path)
    assert_eq(existing, path, "existing key wins")
    assert_eq(none, nil, "existing key does not return pem")
  end

  puts "testflight_ci ok"
end
