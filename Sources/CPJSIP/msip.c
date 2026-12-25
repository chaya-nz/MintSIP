#include "msip.h"
#include <pjsua-lib/pjsua.h>
#include <string.h>
#include <stdio.h>
#include <pthread.h>

#define MAX_CALLS 8

static msip_callbacks g_cb;
static pjsua_transport_id g_tp[3] = { -1, -1, -1 };
static int g_rtp_port;
static int g_ice;
static pjsua_acc_id g_local_acc = PJSUA_INVALID_ID;
static int g_muted[MAX_CALLS];
static pjsua_recorder_id g_rec[MAX_CALLS];
static volatile unsigned g_tls_verify_failed;  // last TLS verify_status that closed a connection

// Swift calls in from arbitrary threads; pjlib requires each to be registered.
static void reg_thread(void) {
    static __thread pj_thread_desc desc;
    if (!pj_thread_is_registered()) {
        pj_thread_t *t;
        pj_bzero(desc, sizeof(desc));
        pj_thread_register("swift", desc, &t);
    }
}

static void copy_str(char *dst, size_t cap, const pj_str_t *s) {
    size_t n = (size_t)s->slen < cap - 1 ? (size_t)s->slen : cap - 1;
    memcpy(dst, s->ptr, n);
    dst[n] = 0;
}

static int valid_call(int call) { return call >= 0 && call < MAX_CALLS; }

// Connect call audio to the sound device, honouring the per-call mute flag.
static void connect_call_audio(pjsua_call_id call) {
    pjsua_conf_port_id port = pjsua_call_get_conf_port(call);
    if (port == PJSUA_INVALID_ID) return;
    pjsua_conf_connect(port, 0);
    if (!g_muted[call]) pjsua_conf_connect(0, port);
    else pjsua_conf_disconnect(0, port);
}

static void on_reg_state2(pjsua_acc_id acc, pjsua_reg_info *info) {
    char reason[128] = "";
    if (info && info->cbparam) copy_str(reason, sizeof(reason), &info->cbparam->reason);
    int code = info && info->cbparam ? info->cbparam->code : 0;
    // A rejected certificate shows up here as a generic transport failure; say what it really was.
    if (code / 100 == 2) g_tls_verify_failed = 0;
    else if (g_tls_verify_failed) {
        const char *why[8]; unsigned n = PJ_ARRAY_SIZE(why);
        pj_ssl_cert_get_verify_status_strings(g_tls_verify_failed, why, &n);
        snprintf(reason, sizeof(reason), "%s", n ? why[0] : "Certificate not trusted");
        code = MSIP_REG_CERT_ERROR;
        g_tls_verify_failed = 0;
    }
    if (g_cb.reg_state) g_cb.reg_state(acc, code, reason);
}

static void on_transport_state(pjsip_transport *tp, pjsip_transport_state state,
                               const pjsip_transport_state_info *info) {
    if (state != PJSIP_TP_STATE_DISCONNECTED || !info || !info->ext_info) return;
    if (tp->key.type != PJSIP_TRANSPORT_TLS && tp->key.type != PJSIP_TRANSPORT_TLS6) return;
    const pjsip_tls_state_info *tls = (const pjsip_tls_state_info *)info->ext_info;
    // Only when the connection was dropped *because* of the certificate, not a later unrelated close.
    if (info->status == PJSIP_TLS_ECERTVERIF && tls->ssl_sock_info
        && tls->ssl_sock_info->verify_status != PJ_SSL_CERT_ESUCCESS)
        g_tls_verify_failed = tls->ssl_sock_info->verify_status;
}

static void on_incoming_call(pjsua_acc_id acc, pjsua_call_id call, pjsip_rx_data *rdata) {
    (void)rdata;
    pjsua_call_info ci;
    char remote[256];
    pjsua_call_get_info(call, &ci);
    copy_str(remote, sizeof(remote), &ci.remote_info);
    if (valid_call(call)) { g_muted[call] = 0; g_rec[call] = PJSUA_INVALID_ID; }
    pjsua_call_answer(call, 180, NULL, NULL);
    if (g_cb.incoming_call) g_cb.incoming_call(acc, call, remote);
}

static void on_call_state(pjsua_call_id call, pjsip_event *e) {
    (void)e;
    pjsua_call_info ci;
    char reason[128], remote[256];
    pjsua_call_get_info(call, &ci);
    copy_str(reason, sizeof(reason), &ci.last_status_text);
    copy_str(remote, sizeof(remote), &ci.remote_info);
    if (ci.state == PJSIP_INV_STATE_DISCONNECTED) msip_record_stop(call);
    if (g_cb.call_state) g_cb.call_state(call, ci.state, ci.last_status, reason, remote);
}

static void on_call_media_state(pjsua_call_id call) {
    pjsua_call_info ci;
    pjsua_call_get_info(call, &ci);
    int active = 0, hold = 0;
    for (unsigned i = 0; i < ci.media_cnt; i++) {
        if (ci.media[i].type != PJMEDIA_TYPE_AUDIO) continue;
        pjsua_call_media_status st = ci.media[i].status;
        if (st == PJSUA_CALL_MEDIA_ACTIVE || st == PJSUA_CALL_MEDIA_REMOTE_HOLD) {
            connect_call_audio(call);
            active = 1;
        }
        if (st == PJSUA_CALL_MEDIA_LOCAL_HOLD || st == PJSUA_CALL_MEDIA_REMOTE_HOLD) hold = 1;
    }
    if (g_cb.call_media) g_cb.call_media(call, active, hold);
}

static void on_buddy_state(pjsua_buddy_id buddy) {
    pjsua_buddy_info bi;
    char status[128];
    if (pjsua_buddy_get_info(buddy, &bi) != PJ_SUCCESS) return;
    copy_str(status, sizeof(status), &bi.status_text);
    if (g_cb.buddy_state) g_cb.buddy_state(buddy, bi.status == PJSUA_BUDDY_STATUS_ONLINE, status);
}

static void on_transfer_status(pjsua_call_id call, int code, const pj_str_t *text,
                               pj_bool_t final, pj_bool_t *cont) {
    (void)text; (void)cont;
    if (g_cb.transfer_status) g_cb.transfer_status(call, code, final);
}

/// The other party can ask us to call someone else (SIP REFER), and PJSIP would do it unasked. The app has no way
/// to show or confirm such a call, so refuse. Transfers done by the provider's server don't use this.
static void on_transfer_request(pjsua_call_id call, const pj_str_t *dst, pjsip_status_code *code) {
    (void)call; (void)dst;
    *code = PJSIP_SC_DECLINE;
}

/// LAN and loopback callers get the local account, which answers with this Mac's LAN contact. A provider
/// account's contact is rewritten to the router's public address, which LAN callers usually can't reach
/// (their ACK never arrives and the call drops after 32 s). Provider calls keep pjsua's normal matching.
static void on_acc_find_for_incoming(const pjsip_rx_data *rdata, pjsua_acc_id *acc_id) {
    if (g_local_acc == PJSUA_INVALID_ID || !pjsua_acc_is_valid(g_local_acc)) return;
    const char *ip = rdata->pkt_info.src_name;
    unsigned a = 0, b = 0;
    if (sscanf(ip, "%u.%u", &a, &b) != 2) return;
    int private_ip = a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31) || (a == 169 && b == 254);
    if (!private_ip) return;
    // A PBX on the LAN calling one of our registered users still goes to that account.
    pjsip_uri *ruri = rdata->msg_info.msg->line.req.uri;
    if (PJSIP_URI_SCHEME_IS_SIP(ruri) || PJSIP_URI_SCHEME_IS_SIPS(ruri)) {
        pjsip_sip_uri *u = (pjsip_sip_uri *)pjsip_uri_get_uri(ruri);
        pjsua_acc_id ids[PJSUA_MAX_ACC];
        unsigned n = PJ_ARRAY_SIZE(ids);
        if (u->user.slen && pjsua_enum_accs(ids, &n) == PJ_SUCCESS) {
            for (unsigned i = 0; i < n; i++) {
                pjsua_acc_info info;
                if (ids[i] == g_local_acc || pjsua_acc_get_info(ids[i], &info) != PJ_SUCCESS) continue;
                char needle[160];
                snprintf(needle, sizeof(needle), "sip:%.*s@", (int)u->user.slen, u->user.ptr);
                if (pj_strstr(&info.acc_uri, &(pj_str_t){needle, (pj_ssize_t)strlen(needle)})) return;
            }
        }
    }
    *acc_id = g_local_acc;
}

int msip_start(const msip_config *c, const msip_callbacks *cb) {
    pj_status_t st;
    g_cb = *cb;
    g_rtp_port = c->rtp_port_min;
    g_ice = c->ice;
    for (int i = 0; i < MAX_CALLS; i++) g_rec[i] = PJSUA_INVALID_ID;

    if ((st = pjsua_create()) != PJ_SUCCESS) return -1;

    pjsua_config ua;
    pjsua_logging_config log;
    pjsua_media_config media;
    pjsua_config_default(&ua);
    pjsua_logging_config_default(&log);
    pjsua_media_config_default(&media);

    ua.max_calls = MAX_CALLS;
    ua.user_agent = pj_str((char *)c->user_agent);
    if (c->stun_server && *c->stun_server) {
        ua.stun_srv_cnt = 1;
        ua.stun_srv[0] = pj_str((char *)c->stun_server);
    }
    ua.cb.on_reg_state2 = &on_reg_state2;
    ua.cb.on_incoming_call = &on_incoming_call;
    ua.cb.on_call_state = &on_call_state;
    ua.cb.on_call_media_state = &on_call_media_state;
    ua.cb.on_buddy_state = &on_buddy_state;
    ua.cb.on_call_transfer_status = &on_transfer_status;
    ua.cb.on_call_transfer_request = &on_transfer_request;
    ua.cb.on_acc_find_for_incoming = &on_acc_find_for_incoming;
    ua.cb.on_transport_state = &on_transport_state;

    log.console_level = 1;
    if (c->log_path && *c->log_path) {
        log.level = 5;
        log.log_filename = pj_str((char *)c->log_path);
    }

    media.no_vad = !c->vad;
    // Adaptive jitter buffer allowed to grow to ~0.5 s: Mac Wi-Fi (AWDL / AirDrop channel hopping) stalls
    // incoming audio for 150-400 ms at a time, and with pjsua's tighter default those packets arrive too
    // late and are played as lost. It only grows when it actually sees such bursts.
    media.jb_max_pre = 500;
    media.jb_max = 1000;
    media.ec_tail_len = c->ec_tail_ms;

    if ((st = pjsua_init(&ua, &log, &media)) != PJ_SUCCESS) { pjsua_destroy(); return -2; }

    pjsua_transport_config tc;
    pjsua_transport_config_default(&tc);
    tc.port = c->source_port;
    pjsua_transport_create(PJSIP_TRANSPORT_UDP, &tc, &g_tp[MSIP_TP_UDP]);
    pjsua_transport_create(PJSIP_TRANSPORT_TCP, &tc, &g_tp[MSIP_TP_TCP]);
    pjsua_transport_config_default(&tc);  // TLS always on an ephemeral port
    // Check the server's certificate chain and name. OpenSSL doesn't read the macOS trust store, so the
    // app hands it the system roots as a PEM file.
    tc.tls_setting.verify_server = PJ_TRUE;
    if (c->tls_ca_file && *c->tls_ca_file) tc.tls_setting.ca_list_file = pj_str((char *)c->tls_ca_file);
    pjsua_transport_create(PJSIP_TRANSPORT_TLS, &tc, &g_tp[MSIP_TP_TLS]);

    if ((st = pjsua_start()) != PJ_SUCCESS) { pjsua_destroy(); return -3; }

    // Offer only what phone carriers use (G.722, G.711), so the INVITE stays under the UDP size limit.
    const char *unused[] = { "speex", "iLBC", "GSM" };
    for (unsigned i = 0; i < PJ_ARRAY_SIZE(unused); i++) {
        pj_str_t id = pj_str((char *)unused[i]);
        pjsua_codec_set_priority(&id, PJMEDIA_CODEC_PRIO_DISABLED);
    }

    // The media threads read RTP off the network; top priority keeps them from dropping frames.
    pjmedia_endpt *me = pjsua_get_pjmedia_endpt();
    for (unsigned i = 0; me && i < pjmedia_endpt_get_thread_count(me); i++) {
        pj_thread_t *t = pjmedia_endpt_get_thread(me, i);
        if (t) pj_thread_set_prio(t, pj_thread_get_prio_max(t));
    }
    return 0;
}

void msip_stop(void) {
    reg_thread();
    pjsua_destroy();
    g_local_acc = PJSUA_INVALID_ID;
}

int msip_account_add(const msip_account *a) {
    reg_thread();
    static const char *tp_param[] = { "", ";transport=tcp", ";transport=tls" };
    char id[512], reg[256], proxy[256];
    const char *tp = tp_param[a->transport];

    if (a->display_name && *a->display_name)
        snprintf(id, sizeof(id), "\"%s\" <sip:%s@%s>", a->display_name, a->username, a->server);
    else
        snprintf(id, sizeof(id), "<sip:%s@%s>", a->username, a->server);
    snprintf(reg, sizeof(reg), "sip:%s%s", a->server, tp);

    pjsua_acc_config cfg;
    pjsua_acc_config_default(&cfg);
    cfg.id = pj_str(id);
    cfg.reg_uri = pj_str(reg);
    cfg.reg_timeout = a->register_refresh > 0 ? a->register_refresh : 300;
    cfg.ka_interval = a->keepalive;
    cfg.allow_contact_rewrite = a->rport;
    cfg.publish_enabled = a->publish_presence;
    cfg.transport_id = g_tp[a->transport];
    cfg.use_srtp = a->srtp == MSIP_SRTP_MANDATORY ? PJMEDIA_SRTP_MANDATORY
                 : a->srtp == MSIP_SRTP_OPTIONAL  ? PJMEDIA_SRTP_OPTIONAL
                 : PJMEDIA_SRTP_DISABLED;
    // SDES-SRTP carries its keys in the SDP, so only allow it over TLS signalling.
    if (cfg.use_srtp != PJMEDIA_SRTP_DISABLED && a->transport != MSIP_TP_TLS) return -2;
    cfg.srtp_secure_signaling = cfg.use_srtp != PJMEDIA_SRTP_DISABLED ? 1 : 0;
    cfg.rtp_cfg.port = g_rtp_port;
    cfg.ice_cfg_use = PJSUA_ICE_CONFIG_USE_CUSTOM;
    cfg.ice_cfg.enable_ice = g_ice;

    if (a->proxy && *a->proxy) {
        snprintf(proxy, sizeof(proxy), "sip:%s%s;lr", a->proxy, tp);
        cfg.proxy_cnt = 1;
        cfg.proxy[0] = pj_str(proxy);
    }

    cfg.cred_count = 1;
    cfg.cred_info[0].realm = pj_str("*");
    cfg.cred_info[0].scheme = pj_str("digest");
    cfg.cred_info[0].username = pj_str((char *)(a->login && *a->login ? a->login : a->username));
    cfg.cred_info[0].data_type = PJSIP_CRED_DATA_PLAIN_PASSWD;
    cfg.cred_info[0].data = pj_str((char *)a->password);

    pjsua_acc_id acc;
    // Stay out of the way of the local account as the default (see msip_local_account_add).
    pj_bool_t make_default = g_local_acc == PJSUA_INVALID_ID || !pjsua_acc_is_valid(g_local_acc);
    if (pjsua_acc_add(&cfg, make_default, &acc) != PJ_SUCCESS) return -1;
    pjsua_acc_set_online_status(acc, PJ_TRUE);
    return acc;
}

int msip_local_account_add(void) {
    reg_thread();
    pjsua_acc_id acc;
    // Default for incoming requests that match no registered account (direct IP / LAN calls), so they're
    // answered with the LAN contact rather than a provider account's NAT-rewritten public address, which the
    // caller often can't reach. Provider calls still match their account by user name.
    if (g_tp[MSIP_TP_UDP] < 0 || pjsua_acc_add_local(g_tp[MSIP_TP_UDP], PJ_TRUE, &acc) != PJ_SUCCESS) return -1;
    g_local_acc = acc;
    return acc;
}

void msip_account_remove(int acc) {
    reg_thread();
    if (pjsua_acc_is_valid(acc)) pjsua_acc_del(acc);
}

int msip_account_set_online(int acc, int online) {
    reg_thread();
    return pjsua_acc_set_online_status(acc, online) == PJ_SUCCESS ? 0 : -1;
}

int msip_call(int acc, const char *uri) {
    reg_thread();
    pj_str_t u = pj_str((char *)uri);
    pjsua_call_setting opt;
    pjsua_call_setting_default(&opt);
    opt.vid_cnt = 0;
    opt.txt_cnt = 0;   // no real-time text stream: phone lines don't use it and it bloats the INVITE
    pjsua_call_id call;
    if (pjsua_call_make_call(acc, &u, &opt, NULL, NULL, &call) != PJ_SUCCESS) return -1;
    if (valid_call(call)) { g_muted[call] = 0; g_rec[call] = PJSUA_INVALID_ID; }
    return call;
}

int msip_answer(int call, int code) {
    reg_thread();
    pjsua_call_setting opt;
    pjsua_call_setting_default(&opt);
    opt.vid_cnt = 0;
    opt.txt_cnt = 0;
    return pjsua_call_answer2(call, &opt, code, NULL, NULL) == PJ_SUCCESS ? 0 : -1;
}

int msip_hangup(int call, int code) {
    reg_thread();
    return pjsua_call_hangup(call, code, NULL, NULL) == PJ_SUCCESS ? 0 : -1;
}

int msip_redirect(int call, const char *uri) {
    reg_thread();
    char contact[300];
    snprintf(contact, sizeof(contact), "<%s>", uri);
    pjsua_msg_data md;
    pjsip_generic_string_hdr hdr;
    pj_str_t name = pj_str("Contact"), value = pj_str(contact);
    pjsua_msg_data_init(&md);
    pjsip_generic_string_hdr_init2(&hdr, &name, &value);
    pj_list_push_back(&md.hdr_list, &hdr);
    return pjsua_call_hangup(call, 302, NULL, &md) == PJ_SUCCESS ? 0 : -1;
}

void msip_hangup_all(void) {
    reg_thread();
    pjsua_call_hangup_all();
}

int msip_hold(int call, int hold) {
    reg_thread();
    pj_status_t st = hold ? pjsua_call_set_hold(call, NULL)
                          : pjsua_call_reinvite(call, PJSUA_CALL_UNHOLD, NULL);
    return st == PJ_SUCCESS ? 0 : -1;
}

int msip_mute(int call, int mute) {
    reg_thread();
    if (!valid_call(call)) return -1;
    g_muted[call] = mute;
    if (pjsua_call_has_media(call)) connect_call_audio(call);
    return 0;
}

int msip_dtmf(int call, const char *digits) {
    reg_thread();
    pj_str_t d = pj_str((char *)digits);
    return pjsua_call_dial_dtmf(call, &d) == PJ_SUCCESS ? 0 : -1;
}

int msip_transfer(int call, const char *uri) {
    reg_thread();
    pj_str_t u = pj_str((char *)uri);
    return pjsua_call_xfer(call, &u, NULL) == PJ_SUCCESS ? 0 : -1;
}

int msip_transfer_attended(int call, int dest_call) {
    reg_thread();
    return pjsua_call_xfer_replaces(call, dest_call, 0, NULL) == PJ_SUCCESS ? 0 : -1;
}

int msip_conference(int a, int b, int join) {
    reg_thread();
    pjsua_conf_port_id pa = pjsua_call_get_conf_port(a), pb = pjsua_call_get_conf_port(b);
    if (pa == PJSUA_INVALID_ID || pb == PJSUA_INVALID_ID) return -1;
    if (join) { pjsua_conf_connect(pa, pb); pjsua_conf_connect(pb, pa); }
    else { pjsua_conf_disconnect(pa, pb); pjsua_conf_disconnect(pb, pa); }
    return 0;
}

int msip_record_start(int call, const char *wav_path) {
    reg_thread();
    if (!valid_call(call) || g_rec[call] != PJSUA_INVALID_ID) return -1;
    pjsua_conf_port_id cp = pjsua_call_get_conf_port(call);
    if (cp == PJSUA_INVALID_ID) return -1;
    pj_str_t p = pj_str((char *)wav_path);
    pjsua_recorder_id rec;
    if (pjsua_recorder_create(&p, 0, NULL, 0, 0, &rec) != PJ_SUCCESS) return -1;
    pjsua_conf_port_id rp = pjsua_recorder_get_conf_port(rec);
    pjsua_conf_connect(cp, rp);   // remote party
    pjsua_conf_connect(0, rp);    // local microphone
    g_rec[call] = rec;
    return 0;
}

void msip_record_stop(int call) {
    reg_thread();
    if (!valid_call(call) || g_rec[call] == PJSUA_INVALID_ID) return;
    pjsua_recorder_destroy(g_rec[call]);
    g_rec[call] = PJSUA_INVALID_ID;
}

int msip_buddy_add(const char *uri, int subscribe) {
    reg_thread();
    pjsua_buddy_config bc;
    pjsua_buddy_config_default(&bc);
    bc.uri = pj_str((char *)uri);
    bc.subscribe = subscribe;
    pjsua_buddy_id id;
    return pjsua_buddy_add(&bc, &id) == PJ_SUCCESS ? id : -1;
}

void msip_buddy_remove(int buddy) {
    reg_thread();
    if (pjsua_buddy_is_valid(buddy)) pjsua_buddy_del(buddy);
}

int msip_audio_devices(msip_audio_dev *out, int max) {
    reg_thread();
    unsigned n = pjmedia_aud_dev_count();
    int k = 0;
    for (unsigned i = 0; i < n && k < max; i++) {
        pjmedia_aud_dev_info info;
        if (pjmedia_aud_dev_get_info((pjmedia_aud_dev_index)i, &info) != PJ_SUCCESS) continue;
        out[k].index = (int)i;
        snprintf(out[k].name, sizeof(out[k].name), "%s", info.name);
        out[k].inputs = (int)info.input_count;
        out[k].outputs = (int)info.output_count;
        k++;
    }
    return k;
}

int msip_set_audio_devices(int capture, int playback) {
    reg_thread();
    if (capture < 0) capture = PJMEDIA_AUD_DEFAULT_CAPTURE_DEV;
    if (playback < 0) playback = PJMEDIA_AUD_DEFAULT_PLAYBACK_DEV;
    return pjsua_set_snd_dev(capture, playback) == PJ_SUCCESS ? 0 : -1;
}

void msip_set_levels(float mic, float speaker) {
    reg_thread();
    pjsua_conf_adjust_rx_level(0, mic);
    pjsua_conf_adjust_tx_level(0, speaker);
}

int msip_sound_activate(void) {
    reg_thread();
    return pjsua_set_snd_dev(PJMEDIA_AUD_DEFAULT_CAPTURE_DEV, PJMEDIA_AUD_DEFAULT_PLAYBACK_DEV) == PJ_SUCCESS ? 0 : -1;
}

void msip_sound_deactivate(void) {
    reg_thread();
    pjsua_set_no_snd_dev();
}

int msip_call_rx_stats(int call, unsigned *packets, unsigned *lost, unsigned *jitter_ms) {
    reg_thread();
    pjsua_stream_stat st;
    if (!pjsua_call_is_active(call) || pjsua_call_get_stream_stat(call, 0, &st) != PJ_SUCCESS) return -1;
    *packets = st.rtcp.rx.pkt;
    *lost = st.rtcp.rx.loss;
    *jitter_ms = st.rtcp.rx.jitter.mean / 1000;
    return 0;
}
