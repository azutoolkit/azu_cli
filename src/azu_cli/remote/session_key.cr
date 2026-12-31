require "digest/sha256"
require "json"
require "openssl"
require "random/secure"
require "./documents"

module AzuCLI::Remote
  # The key of one session: made when it starts, in memory only. It signs a proof (DPoP, RFC 9449) for each request.
  class SessionKey
    @[Link("crypto")]
    lib Lib
      fun EVP_PKEY_new_raw_private_key(type : LibC::Int, engine : Void*, key : UInt8*, size : LibC::SizeT) : Void*
      fun EVP_PKEY_get_raw_public_key(key : Void*, output : UInt8*, size : LibC::SizeT*) : LibC::Int
      fun EVP_PKEY_free(key : Void*) : Void
      fun EVP_DigestSignInit(context : LibCrypto::EVP_MD_CTX, key_context : Void**, digest : Void*, engine : Void*, key : Void*) : LibC::Int
      fun EVP_DigestSign(context : LibCrypto::EVP_MD_CTX, signature : UInt8*, size : LibC::SizeT*, data : UInt8*, length : LibC::SizeT) : LibC::Int
    end

    ED25519 = 1087

    getter public_key : Bytes
    @key : Void*

    def initialize(seed : Bytes = Random::Secure.random_bytes(32))
      @key = Lib.EVP_PKEY_new_raw_private_key(ED25519, nil, seed, seed.size)
      raise OpenSSL::Error.new("EVP_PKEY_new_raw_private_key") if @key.null?
      @public_key = Bytes.new(32)
      size = LibC::SizeT.new(32)
      check Lib.EVP_PKEY_get_raw_public_key(@key, @public_key, pointerof(size))
    end

    def finalize
      Lib.EVP_PKEY_free(@key)
    end

    # The key is not for a log.
    def inspect(io : IO) : Nil
      io << "#<AzuCLI::Remote::SessionKey " << thumbprint << '>'
    end

    # RFC 7638.
    def thumbprint : String
      Documents.encode(Digest::SHA256.digest(%({"crv":"Ed25519","kty":"OKP","x":"#{x}"})).to_slice)
    end

    # For one request that carries *token*. *skew* is how far the server's clock is ahead.
    def proof(method : String, url : String, token : String, skew : Time::Span = Time::Span.zero) : String
      header = {typ: "dpop+jwt", alg: "EdDSA", jwk: {kty: "OKP", crv: "Ed25519", x: x}}
      payload = {htm: method, htu: url, iat: (Time.utc + skew).to_unix, jti: Random::Secure.urlsafe_base64(16), ath: Documents.encode(Digest::SHA256.digest(token).to_slice)}
      signed = "#{Documents.encode(header.to_json)}.#{Documents.encode(payload.to_json)}"
      "#{signed}.#{Documents.encode(sign(signed.to_slice))}"
    end

    def sign(data : Bytes) : Bytes
      context = LibCrypto.evp_md_ctx_new
      signature = Bytes.new(64)
      size = LibC::SizeT.new(64)
      check Lib.EVP_DigestSignInit(context, nil, nil, nil, @key)
      check Lib.EVP_DigestSign(context, signature, pointerof(size), data, data.size)
      signature
    ensure
      LibCrypto.evp_md_ctx_free(context) if context
    end

    private def x : String
      Documents.encode(@public_key)
    end

    private def check(result : LibC::Int) : Nil
      raise OpenSSL::Error.new("Ed25519") unless result == 1
    end
  end
end
