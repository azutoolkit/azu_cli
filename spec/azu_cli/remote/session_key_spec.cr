require "./dashboard_helpers"

describe AzuCLI::Remote::SessionKey do
  it "signs as RFC 8032 says" do
    key = AzuCLI::Remote::SessionKey.new("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60".hexbytes)
    key.public_key.hexstring.should eq "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"
    key.sign(Bytes.empty).hexstring.should eq "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"
    # RFC 8037, appendix A.3
    key.thumbprint.should eq "kPrK_qmxVWaYVA9wwBF6Iuo3vVzz7TxHCTwXBygrS4k"
  end

  it "makes a proof for one request, by the app's clock" do
    key = AzuCLI::Remote::SessionKey.new
    head, body, signature = key.proof("GET", "https://ledger.example.com/web-1/dev-dashboard", "token", 1.hour).split('.')
    header, claims = {head, body}.map { |part| JSON.parse(Base64.decode_string(part)) }
    {header["typ"], header["alg"]}.should eq({"dpop+jwt", "EdDSA"})
    header["jwk"].as_h.keys.should eq %w[kty crv x]
    {claims["htm"], claims["htu"]}.should eq({"GET", "https://ledger.example.com/web-1/dev-dashboard"})
    claims["ath"].should eq Base64.urlsafe_encode(Digest::SHA256.digest("token"), padding: false)
    claims["iat"].as_i64.should be_close(1.hour.from_now.to_unix, 2)
    Base64.decode(signature).should eq key.sign("#{head}.#{body}".to_slice)
    key.proof("GET", "x", "token").should_not eq key.proof("GET", "x", "token")
  end

  it "keeps the key out of what it prints of itself" do
    AzuCLI::Remote::SessionKey.new.inspect.should match /\A#<AzuCLI::Remote::SessionKey [\w-]{43}>\z/
  end
end
