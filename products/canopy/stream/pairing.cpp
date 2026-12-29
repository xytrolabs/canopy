// pairing.cpp — the GameStream pairing handshake.

#include "pairing.h"

#include <cstdio>
#include <cstring>
#include <filesystem>
#include <format>
#include <fstream>
#include <openssl/asn1.h>
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/rand.h>
#include <openssl/rsa.h>
#include <openssl/sha.h>
#include <openssl/x509.h>
#include <sstream>
#include <vector>

namespace canopy::stream {

  namespace {
    std::string toHex(std::string_view bytes) {
      static constexpr char kDigits[] = "0123456789ABCDEF";
      std::string out;
      out.reserve(bytes.size() * 2);
      for (const unsigned char c : bytes) {
        out += kDigits[c >> 4];
        out += kDigits[c & 0x0F];
      }
      return out;
    }

    std::string fromHex(std::string_view hex) {
      std::string out;
      out.reserve(hex.size() / 2);
      auto digit = [](char c) -> int {
        if (c >= '0' && c <= '9') {
          return c - '0';
        }
        if (c >= 'a' && c <= 'f') {
          return c - 'a' + 10;
        }
        if (c >= 'A' && c <= 'F') {
          return c - 'A' + 10;
        }
        return -1;
      };
      for (size_t i = 0; i + 1 < hex.size(); i += 2) {
        const int high = digit(hex[i]);
        const int low = digit(hex[i + 1]);
        if (high < 0 || low < 0) {
          break;
        }
        out += static_cast<char>((high << 4) | low);
      }
      return out;
    }

    std::string randomBytes(size_t count) {
      std::string out(count, '\0');
      RAND_bytes(reinterpret_cast<unsigned char*>(out.data()), static_cast<int>(count));
      return out;
    }

    std::string sha256(std::string_view data) {
      unsigned char digest[SHA256_DIGEST_LENGTH];
      unsigned int length = 0;
      EVP_Digest(data.data(), data.size(), digest, &length, EVP_sha256(), nullptr);
      return std::string(reinterpret_cast<char*>(digest), length);
    }

    // AES-128-ECB with padding off: the GameStream pairing messages are always
    // a multiple of the block size, and padding would change the length the
    // client expects back.
    std::string aesEcb(const std::string& key, std::string_view input, bool encrypt) {
      if (key.size() < 16) {
        return {};
      }
      EVP_CIPHER_CTX* ctx = EVP_CIPHER_CTX_new();
      if (ctx == nullptr) {
        return {};
      }
      std::string out(input.size() + 16, '\0');
      int written = 0;
      int total = 0;
      const bool ok = encrypt
          ? (EVP_EncryptInit_ex(ctx, EVP_aes_128_ecb(), nullptr, reinterpret_cast<const unsigned char*>(key.data()), nullptr) == 1
             && EVP_CIPHER_CTX_set_padding(ctx, 0) == 1
             && EVP_EncryptUpdate(ctx, reinterpret_cast<unsigned char*>(out.data()), &written,
                                  reinterpret_cast<const unsigned char*>(input.data()), static_cast<int>(input.size())) == 1
             && EVP_EncryptFinal_ex(ctx, reinterpret_cast<unsigned char*>(out.data()) + written, &total) == 1)
          : (EVP_DecryptInit_ex(ctx, EVP_aes_128_ecb(), nullptr, reinterpret_cast<const unsigned char*>(key.data()), nullptr) == 1
             && EVP_CIPHER_CTX_set_padding(ctx, 0) == 1
             && EVP_DecryptUpdate(ctx, reinterpret_cast<unsigned char*>(out.data()), &written,
                                  reinterpret_cast<const unsigned char*>(input.data()), static_cast<int>(input.size())) == 1
             && EVP_DecryptFinal_ex(ctx, reinterpret_cast<unsigned char*>(out.data()) + written, &total) == 1);
      EVP_CIPHER_CTX_free(ctx);
      if (!ok) {
        return {};
      }
      out.resize(static_cast<size_t>(written + total));
      return out;
    }

    std::string certDer(X509* cert) {
      unsigned char* buffer = nullptr;
      const int length = i2d_X509(cert, &buffer);
      if (length <= 0 || buffer == nullptr) {
        return {};
      }
      std::string out(reinterpret_cast<char*>(buffer), static_cast<size_t>(length));
      OPENSSL_free(buffer);
      return out;
    }

    // The signature bytes of the certificate itself, which the pairing hash
    // covers. This is what binds the handshake to the server's identity.
    //
    // OpenSSL 4 keeps ASN1_STRING opaque, so the bytes come through the
    // accessors rather than the struct fields.
    std::string certSignature(X509* cert) {
      const ASN1_BIT_STRING* signature = nullptr;
      X509_get0_signature(&signature, nullptr, cert);
      if (signature == nullptr) {
        return {};
      }
      const unsigned char* data = ASN1_STRING_get0_data(signature);
      const int length = ASN1_STRING_get_length(signature);
      if (data == nullptr || length <= 0) {
        return {};
      }
      return std::string(reinterpret_cast<const char*>(data), static_cast<size_t>(length));
    }

    std::string signData(EVP_PKEY* key, std::string_view data) {
      EVP_MD_CTX* ctx = EVP_MD_CTX_new();
      if (ctx == nullptr) {
        return {};
      }
      size_t length = 0;
      std::string out;
      if (EVP_DigestSignInit(ctx, nullptr, EVP_sha256(), nullptr, key) == 1
          && EVP_DigestSign(ctx, nullptr, &length, reinterpret_cast<const unsigned char*>(data.data()), data.size()) == 1) {
        out.resize(length);
        if (EVP_DigestSign(ctx, reinterpret_cast<unsigned char*>(out.data()), &length,
                           reinterpret_cast<const unsigned char*>(data.data()), data.size()) == 1) {
          out.resize(length);
        } else {
          out.clear();
        }
      }
      EVP_MD_CTX_free(ctx);
      return out;
    }

    bool verifyData(X509* cert, std::string_view data, std::string_view signature) {
      if (cert == nullptr) {
        return false;
      }
      EVP_PKEY* key = X509_get0_pubkey(cert);
      if (key == nullptr) {
        return false;
      }
      EVP_MD_CTX* ctx = EVP_MD_CTX_new();
      if (ctx == nullptr) {
        return false;
      }
      const bool ok = EVP_DigestVerifyInit(ctx, nullptr, EVP_sha256(), nullptr, key) == 1
          && EVP_DigestVerify(ctx, reinterpret_cast<const unsigned char*>(signature.data()), signature.size(),
                              reinterpret_cast<const unsigned char*>(data.data()), data.size()) == 1;
      EVP_MD_CTX_free(ctx);
      return ok;
    }

    X509* parseCert(const std::string& der) {
      const unsigned char* pointer = reinterpret_cast<const unsigned char*>(der.data());
      return d2i_X509(nullptr, &pointer, static_cast<long>(der.size()));
    }

    std::string xmlEscape(std::string_view text) {
      std::string out;
      for (const char c : text) {
        switch (c) {
        case '&':
          out += "&amp;";
          break;
        case '<':
          out += "&lt;";
          break;
        case '>':
          out += "&gt;";
          break;
        default:
          out += c;
          break;
        }
      }
      return out;
    }

    std::string pairResponse(bool paired, const std::string& extra) {
      std::string xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<root status_code=\"200\">\n";
      xml += std::format("  <paired>{}</paired>\n", paired ? 1 : 0);
      xml += extra;
      xml += "</root>\n";
      return xml;
    }

    std::string pairError(int status, const std::string& message) {
      return std::format(
          "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<root status_code=\"{}\" status_message=\"{}\"/>\n", status,
          xmlEscape(message)
      );
    }
  } // namespace

  Pairing::Pairing() = default;

  bool Pairing::loadOrCreate(const std::string& stateDir, std::string* error) {
    std::error_code ec;
    std::filesystem::create_directories(stateDir, ec);

    const std::string certPath = stateDir + "/server.crt";
    const std::string keyPath = stateDir + "/server.key";
    const std::string pinPath = stateDir + "/pin.txt";
    const std::string pairedPath = stateDir + "/paired.txt";

    // The PIN is what the user types into Moonlight. It is generated once and
    // kept, so a re-pair does not need a new one.
    {
      std::ifstream pinFile(pinPath);
      std::string line;
      if (std::getline(pinFile, line) && line.size() == 4) {
        m_pin = line;
      }
    }
    if (m_pin.empty()) {
      m_pin = std::to_string(1000 + (std::stoi(toHex(randomBytes(2)), nullptr, 16) % 9000));
      std::ofstream pinFile(pinPath);
      pinFile << m_pin << "\n";
    }

    {
      std::ifstream pairedFile(pairedPath);
      std::string line;
      while (std::getline(pairedFile, line)) {
        if (!line.empty()) {
          m_paired.insert(line);
        }
      }
    }

    // The certificate is self-signed and generated once. Moonlight pins it on
    // first pair, so regenerating it would silently unpair every device.
    X509* cert = nullptr;
    EVP_PKEY* key = nullptr;
    if (std::filesystem::exists(certPath) && std::filesystem::exists(keyPath)) {
      FILE* certFile = std::fopen(certPath.c_str(), "r");
      if (certFile != nullptr) {
        cert = PEM_read_X509(certFile, nullptr, nullptr, nullptr);
        std::fclose(certFile);
      }
      FILE* keyFile = std::fopen(keyPath.c_str(), "r");
      if (keyFile != nullptr) {
        key = PEM_read_PrivateKey(keyFile, nullptr, nullptr, nullptr);
        std::fclose(keyFile);
      }
    }

    if (cert == nullptr || key == nullptr) {
      if (cert != nullptr) {
        X509_free(cert);
      }
      if (key != nullptr) {
        EVP_PKEY_free(key);
      }

      EVP_PKEY_CTX* keyContext = EVP_PKEY_CTX_new_id(EVP_PKEY_RSA, nullptr);
      if (keyContext == nullptr || EVP_PKEY_keygen_init(keyContext) != 1
          || EVP_PKEY_CTX_set_rsa_keygen_bits(keyContext, 2048) != 1
          || EVP_PKEY_keygen(keyContext, &key) != 1) {
        if (keyContext != nullptr) {
          EVP_PKEY_CTX_free(keyContext);
        }
        *error = "could not generate the server key";
        return false;
      }
      EVP_PKEY_CTX_free(keyContext);

      cert = X509_new();
      if (cert == nullptr) {
        EVP_PKEY_free(key);
        *error = "could not allocate the server certificate";
        return false;
      }
      X509_set_version(cert, 2);
      ASN1_INTEGER_set(X509_get_serialNumber(cert), 1);
      X509_gmtime_adj(X509_getm_notBefore(cert), 0);
      X509_gmtime_adj(X509_getm_notAfter(cert), 60L * 60 * 24 * 365 * 10);
      X509_set_pubkey(cert, key);
      const X509_NAME* name = X509_get_subject_name(cert);
      X509_NAME_add_entry_by_txt(
          const_cast<X509_NAME*>(name), "CN", MBSTRING_ASC, reinterpret_cast<const unsigned char*>("Canopy"), -1, -1, 0
      );
      X509_set_issuer_name(cert, name);
      if (X509_sign(cert, key, EVP_sha256()) == 0) {
        X509_free(cert);
        EVP_PKEY_free(key);
        *error = "could not sign the server certificate";
        return false;
      }

      FILE* certFile = std::fopen(certPath.c_str(), "w");
      if (certFile != nullptr) {
        PEM_write_X509(certFile, cert);
        std::fclose(certFile);
      }
      FILE* keyFile = std::fopen(keyPath.c_str(), "w");
      if (keyFile != nullptr) {
        PEM_write_PrivateKey(keyFile, key, nullptr, nullptr, 0, nullptr, nullptr);
        std::fclose(keyFile);
      }
      std::filesystem::permissions(keyPath, std::filesystem::perms::owner_read | std::filesystem::perms::owner_write, ec);
    }

    m_certDer = certDer(cert);
    m_certSignature = certSignature(cert);
    X509_free(cert);
    // The key is kept: phase 3 signs the server secret with it, and the client
    // verifies that signature against the certificate it received in phase 1.
    m_key = key;

    if (m_certDer.empty()) {
      *error = "the server certificate could not be encoded";
      return false;
    }
    return true;
  }

  void Pairing::setPin(const std::string& pin) {
    m_pin = pin;
  }

  bool Pairing::isPaired(const std::string& uniqueId) const {
    return m_paired.contains(uniqueId);
  }

  std::string Pairing::getServerCert(
      const std::string& uniqueId, const std::string& deviceName, const std::string& saltHex,
      const std::string& clientCertHex
  ) {
    const std::string salt = fromHex(saltHex);
    if (salt.size() < 16) {
      return pairError(400, "Salt too short");
    }

    PairingSession session;
    session.uniqueId = uniqueId;
    session.deviceName = deviceName;
    session.clientCertDer = fromHex(clientCertHex);
    // The AES key is SHA256(salt || pin), truncated to 16 bytes. The PIN never
    // crosses the wire; both sides derive the same key from it.
    session.cipherKey = sha256(salt.substr(0, 16) + m_pin).substr(0, 16);
    session.phase = 1;
    m_sessions[uniqueId] = session;

    return pairResponse(true, std::format("  <plaincert>{}</plaincert>\n", toHex(m_certDer)));
  }

  std::string Pairing::clientChallenge(const std::string& uniqueId, const std::string& challengeHex) {
    const auto it = m_sessions.find(uniqueId);
    if (it == m_sessions.end() || it->second.phase != 1) {
      return pairError(400, "Out of order call to clientchallenge");
    }
    PairingSession& session = it->second;

    const std::string decrypted = aesEcb(session.cipherKey, fromHex(challengeHex), false);
    if (decrypted.empty()) {
      return pairError(400, "Could not decrypt the client challenge");
    }

    session.serverSecret = randomBytes(16);
    session.serverChallenge = randomBytes(16);

    // SHA256(clientChallenge || certSignature || serverSecret), then the server
    // challenge, all encrypted with the PIN-derived key.
    std::string plaintext = decrypted;
    plaintext += m_certSignature;
    plaintext += session.serverSecret;
    const std::string hash = sha256(plaintext);

    std::string response = hash;
    response += session.serverChallenge;
    const std::string encrypted = aesEcb(session.cipherKey, response, true);
    if (encrypted.empty()) {
      return pairError(500, "Could not encrypt the challenge response");
    }

    session.phase = 2;
    return pairResponse(true, std::format("  <challengeresponse>{}</challengeresponse>\n", toHex(encrypted)));
  }

  std::string Pairing::serverChallengeResp(const std::string& uniqueId, const std::string& encryptedHex) {
    const auto it = m_sessions.find(uniqueId);
    if (it == m_sessions.end() || it->second.phase != 2) {
      return pairError(400, "Out of order call to serverchallengeresp");
    }
    PairingSession& session = it->second;

    const std::string decrypted = aesEcb(session.cipherKey, fromHex(encryptedHex), false);
    if (decrypted.empty()) {
      return pairError(400, "Could not decrypt the client response");
    }
    session.clientHash = decrypted;

    // The server's secret, signed with its key. The client verifies this
    // against the certificate it received in phase 1, so the response is the
    // secret followed by the signature - the same shape Apollo sends.
    std::string secret = session.serverSecret;
    const std::string signature = signData(static_cast<EVP_PKEY*>(m_key), secret);
    if (signature.empty()) {
      return pairError(500, "Could not sign the server secret");
    }
    secret += signature;

    session.phase = 3;
    return pairResponse(true, std::format("  <pairingsecret>{}</pairingsecret>\n", toHex(secret)));
  }

  std::string Pairing::clientPairingSecret(const std::string& uniqueId, const std::string& secretHex) {
    const auto it = m_sessions.find(uniqueId);
    if (it == m_sessions.end() || it->second.phase != 3) {
      return pairError(400, "Out of order call to clientpairingsecret");
    }
    PairingSession& session = it->second;

    const std::string data = fromHex(secretHex);
    if (data.size() <= 16) {
      return pairError(400, "Client pairing secret too short");
    }
    const std::string secret = data.substr(0, 16);
    const std::string signature = data.substr(16);

    // The client's hash must match SHA256(serverChallenge || clientCertSignature
    // || clientSecret), and its signature must verify against its certificate.
    X509* clientCert = parseCert(session.clientCertDer);
    if (clientCert == nullptr) {
      return pairError(400, "Invalid client certificate");
    }
    const std::string clientCertSignature = certSignature(clientCert);

    std::string expected = session.serverChallenge;
    expected += clientCertSignature;
    expected += secret;
    const std::string hash = sha256(expected);

    const bool hashMatches = hash.size() == session.clientHash.size()
        && std::memcmp(hash.data(), session.clientHash.data(), hash.size()) == 0;
    const bool signatureValid = verifyData(clientCert, secret, signature);
    X509_free(clientCert);

    if (!hashMatches || !signatureValid) {
      m_sessions.erase(it);
      return pairResponse(false, "");
    }

    m_paired.insert(uniqueId);
    m_sessions.erase(it);
    return pairResponse(true, "");
  }

} // namespace canopy::stream
