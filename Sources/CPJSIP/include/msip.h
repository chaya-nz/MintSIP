// Thin C facade over pjsua so Swift never touches pjlib macros or structs.
#ifndef MSIP_H
#define MSIP_H

#include <stdint.h>

typedef enum { MSIP_TP_UDP = 0, MSIP_TP_TCP = 1, MSIP_TP_TLS = 2 } msip_transport;
typedef enum { MSIP_SRTP_OFF = 0, MSIP_SRTP_OPTIONAL = 1, MSIP_SRTP_MANDATORY = 2 } msip_srtp;

typedef struct {
    const char *user_agent;
    const char *stun_server;      // "" = none
    const char *log_path;         // "" = no log file
    int source_port;              // 0 = any
    int rtp_port_min;             // 0 = default
    int ice;
    int vad;
    int ec_tail_ms;               // 0 = disable echo cancellation
    const char *tls_ca_file;      // PEM bundle of trusted roots for TLS server checks
    int allow_direct;             // 0 = refuse calls that don't come from the provider
} msip_config;

// reg_state code when the TLS server's certificate failed verification (SIP's "Invalid Certificate").
#define MSIP_REG_CERT_ERROR 495

typedef struct {
    const char *server;           // registrar / domain host[:port]
    const char *proxy;            // "" = none
    const char *domain;           // host used in SIP addresses, "" = server
    const char *username;
    const char *login;            // auth id, "" = username
    const char *password;
    const char *display_name;
    msip_transport transport;
    msip_srtp srtp;                // anything but OFF needs transport TLS, else msip_account_add fails
    int publish_presence;
    int register_refresh;         // seconds
    int keepalive;                // seconds, 0 = off
    int rport;
} msip_account;

typedef struct {
    void (*reg_state)(int acc, int code, const char *reason);
    // direct_from = "" for the provider's calls. Otherwise the address a direct call came from: anyone who can
    // reach this device may have sent it.
    void (*incoming_call)(int call, const char *direct_from, const char *remote_uri);
    void (*call_state)(int call, int state, int last_code, const char *reason, const char *remote_uri);
    // on_hold: 1 = by us, 2 = by the other side only
    void (*call_media)(int call, int active, int on_hold, int encrypted);
    void (*buddy_state)(int buddy, int online, const char *status);
    void (*transfer_status)(int call, int code, int final);
} msip_callbacks;

typedef struct {
    int index;
    char name[128];
    int inputs;
    int outputs;
} msip_audio_dev;

int  msip_start(const msip_config *cfg, const msip_callbacks *cb);
void msip_stop(void);

int  msip_account_add(const msip_account *a);       // returns acc id or <0
void msip_account_remove(int acc);
int  msip_local_account_add(void);                  // serverless account on the UDP transport
int  msip_account_set_online(int acc, int online);  // presence status

int  msip_call(int acc, const char *uri);           // returns call id or <0
int  msip_answer(int call, int code);
int  msip_hangup(int call, int code);
int  msip_redirect(int call, const char *uri);       // 302 Moved Temporarily
void msip_hangup_all(void);
int  msip_hold(int call, int hold);
int  msip_mute(int call, int mute);
int  msip_dtmf(int call, const char *digits);
int  msip_transfer(int call, const char *uri);
int  msip_transfer_attended(int call, int dest_call);
int  msip_conference(int call_a, int call_b, int join);
int  msip_record_start(int call, const char *wav_path);
// Incoming audio quality so far: packets received, packets lost, mean jitter (ms). 0 on success.
int  msip_call_rx_stats(int call, unsigned *packets, unsigned *lost, unsigned *jitter_ms);
void msip_record_stop(int call);

int  msip_buddy_add(const char *uri, int subscribe);
void msip_buddy_remove(int buddy);

int  msip_audio_devices(msip_audio_dev *out, int max);
int  msip_set_audio_devices(int capture, int playback);  // -1 = default
void msip_set_levels(float mic, float speaker);

// iOS/CallKit: open the sound device only once the system has activated the audio session.
int  msip_sound_activate(void);
void msip_sound_deactivate(void);

#endif
