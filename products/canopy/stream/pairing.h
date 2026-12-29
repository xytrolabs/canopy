// pairing.h — the GameStream pairing handshake.
//
// A Moonlight client will not stream from a host it has not paired with. The
// handshake is four round trips over /pair, and it proves both sides know the
// same 4-digit PIN without ever sending it:
//
//   1. getservercert   client sends salt + its certificate; server derives the
//                      AES key from SHA256(salt || pin) and returns its own cert
//   2. clientchallenge client sends a challenge encrypted with that key; server
//                      answers with SHA256(challenge || certSignature || secret)
//                      and a fresh server challenge, encrypted
//   3. serverchallengeresp  client returns its own hash; server signs its secret
//   4. clientpairingsecret  client sends its secret + signature; server verifies
//                      the hash and the signature, and the device is paired
//
// The server certificate is self-signed and generated once, on first run.

#pragma once

#include <cstdint>
#include <map>
#include <set>
#include <string>

namespace canopy::stream {

  // One in-flight handshake, keyed by the client's uniqueid.
  struct PairingSession {
    std::string uniqueId;
    std::string deviceName;
    std::string clientCertDer;
    std::string cipherKey;       // 16 bytes: SHA256(salt || pin)[0..16]
    std::string serverSecret;    // 16 random bytes
    std::string serverChallenge; // 16 random bytes
    std::string clientHash;      // 32 bytes, from serverchallengeresp
    int phase = 0;
  };

  class Pairing {
  public:
    Pairing();

    // Loads the server certificate from `stateDir`, generating one on first run.
    bool loadOrCreate(const std::string& stateDir, std::string* error);

    // The PIN the user types into Moonlight. Generated when not set.
    void setPin(const std::string& pin);
    const std::string& pin() const { return m_pin; }

    // Each handler returns the XML body for the /pair response.
    std::string getServerCert(
        const std::string& uniqueId, const std::string& deviceName, const std::string& saltHex,
        const std::string& clientCertHex
    );
    std::string clientChallenge(const std::string& uniqueId, const std::string& challengeHex);
    std::string serverChallengeResp(const std::string& uniqueId, const std::string& encryptedHex);
    std::string clientPairingSecret(const std::string& uniqueId, const std::string& secretHex);

    bool isPaired(const std::string& uniqueId) const;
    bool anyPaired() const { return !m_paired.empty(); }

  private:
    std::string m_certPem;
    std::string m_keyPem;
    std::string m_certDer;
    std::string m_certSignature;
    std::string m_pin;
    // The server's private key, kept so phase 3 can sign the server secret.
    // Opaque here so this header does not pull OpenSSL into every includer.
    void* m_key = nullptr;
    std::map<std::string, PairingSession> m_sessions;
    std::set<std::string> m_paired;
  };

} // namespace canopy::stream
