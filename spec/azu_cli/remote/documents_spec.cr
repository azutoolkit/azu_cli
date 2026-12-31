require "./dashboard_helpers"

private alias Documents = AzuCLI::Remote::Documents

private def request(reason = "Checkout answers 500", person = "ana", minutes = 60) : Documents::Request
  Documents::Request.new("https://ledger.example.com", "Ledger", person, "SHA256:abc", reason, "OPS-7", minutes)
end

private def text_of(value) : String
  "#{Documents::Request::PREFIX}#{Documents.encode(value.to_json)}."
end

describe AzuCLI::Remote::Documents do
  it "finds a request in what a chat made of it" do
    text = request.to_text
    text.should match /\Aazu-request:[A-Za-z0-9_-]+\.\z/
    quoted = "sure, sign this:\n> \"#{text[0, 90]}\n#{text[90..]}\". Thanks."
    Documents::Request.read(quoted).should eq request
  end

  it "sends a message in lines that a terminal takes whole, and reads it when a chat quotes it" do
    message = request("why " * 74, "a" * 60).to_message
    message.lines.last.size.should be <= 76
    message.partition("azu-request:")[2].lines.max_of(&.size).should be <= 76
    message.partition("azu-request:")[2].size.should be > 600
    Documents::Request.read(message.lines.map { |line| "> #{line}" }.join('\n')).reason.should eq ("why " * 74).strip
    signed = Documents::Signed.new(Documents::Approval.new(request, "sam", 30).to_json, Bytes.new(200, 7))
    Documents::Signed.read(signed.to_message).should eq signed
  end

  it "refuses a text of which the end is missing, or that is something else" do
    text = request.to_text
    {text.rchop, text[0, 60], "hello", text.sub("request", "approval"), "azu-request:%%%.", "azu-request:."}.each do |broken|
      expect_raises(Documents::Malformed) { Documents::Request.read(broken) }
    end
  end

  it "refuses what an approver would not see as it is" do
    {"ok\e[2K", "a\u{202E}b", "a\u{200B}b", "a\u{2800}b", "a\u{E0041}b", "a\u{00A0}\u{0000}", "", "x" * 301}.each { |reason| expect_raises(Documents::Malformed) { request(reason) } }
    expect_raises(Documents::Malformed) { request(person: "") }
    expect_raises(Documents::Malformed) { request(minutes: 0) }
    request("a  b\n c").reason.should eq "a b c"

    fields = JSON.parse(request.to_json).as_h
    {"app" => "Staging, https://staging.example.com", "url" => "https://a.example.com b"}.each do |name, value|
      padded = value.ljust(80) + "x"
      expect_raises(Documents::Malformed) { Documents::Request.read(text_of(fields.merge({name => JSON::Any.new(padded)}))) }
    end
    {"reason", "ticket", "person", "app"}.each do |name|
      {"a   b", "a\nb", "a\u{2028}b"}.each do |value|
        expect_raises(Documents::Malformed) { Documents::Request.read(text_of(fields.merge({name => JSON::Any.new(value)}))) }
      end
    end
  end

  it "refuses an approval that would write on the terminal" do
    fields = JSON.parse(Documents::Approval.new(request, "sam", 30).to_json).as_h
    text = ->(changed : Hash(String, JSON::Any)) { Documents::Signed.new(changed.to_json, Bytes[1]).to_text }
    Documents::Signed.read(text.call(fields)).approval.approver.should eq "sam"
    {"approver", "person", "url", "reason", "key"}.each do |name|
      expect_raises(Documents::Malformed) { Documents::Signed.read(text.call(fields.merge({name => JSON::Any.new("sam\e[2J")}))) }
    end
  end

  it "refuses a request that asks for something this version does not know" do
    fields = JSON.parse(request.to_json).as_h
    Documents::Request.read(text_of(fields)).should eq request
    {fields.merge({"v" => JSON::Any.new(2_i64)}), fields.merge({"scope" => JSON::Any.new("dashboard:data")}), fields.merge({"action" => JSON::Any.new("flag")})}.each do |other|
      expect_raises(Documents::Malformed) { Documents::Request.read(text_of(other)) }
    end
  end

  # azu refuses a field it does not know, so a change here needs one there: src/azu/dev/remote/signed_approvals.cr.
  it "writes the fields azu reads" do
    now = Time.unix(1_800_000_000)
    approval = Documents::Approval.new(request, "sam", 30, now)
    JSON.parse(approval.to_json).as_h.keys.sort!.should eq %w[approved_at approver asked_at ends_at key minutes person reason scope ticket url v]
    {approval.approved_at, approval.ends_at}.should eq({1_800_000_000, 1_800_001_800})

    signed = Documents::Signed.new(approval.to_json, Bytes[1, 2, 3])
    Documents::Signed.read(signed.to_text).should eq signed
    JSON.parse(Documents.session(signed, "thumb")).should eq JSON.parse({v: 1, url: approval.url, approval: Digest::SHA256.hexdigest(signed.document), jkt: "thumb"}.to_json)
    JSON.parse(Documents.revocation(signed)).should eq JSON.parse({v: 1, url: approval.url, approval: signed.id}.to_json)
  end
end
