#include "rime_shim.h"

#include <rime_api.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/// 进程内 librime 全局状态只允许初始化一次；引擎销毁时仅在拥有者处 finalize。
static bool g_initialized = false;
static bool g_owner = false;

struct SwRimeEngine {
    RimeApi* api;
    RimeSessionId session;
    char* shared_dir;
    char* user_dir;
    char* log_dir;
    char* schema_id;
    bool ready;
};

static char* sw_strdup(const char* s) {
    if (!s) return NULL;
    size_t n = strlen(s) + 1;
    char* copy = (char*)malloc(n);
    if (copy) memcpy(copy, s, n);
    return copy;
}

const char* sw_rime_version(void) {
    RimeApi* api = rime_get_api();
    if (api && api->get_version) {
        const char* v = api->get_version();
        return v ? v : "unknown";
    }
    return "unavailable";
}

SwRimeEngine* sw_rime_create(const char* shared_dir,
                             const char* user_dir,
                             const char* log_dir,
                             const char* schema_id,
                             char* errbuf,
                             size_t errlen) {
    if (errbuf && errlen > 0) errbuf[0] = '\0';
    RimeApi* api = rime_get_api();
    if (!api) {
        if (errbuf) snprintf(errbuf, errlen, "rime_get_api 返回空，librime 未正确链接");
        return NULL;
    }
    if (!shared_dir || !user_dir) {
        if (errbuf) snprintf(errbuf, errlen, "缺少词库目录或用户目录");
        return NULL;
    }
    SwRimeEngine* e = (SwRimeEngine*)calloc(1, sizeof(SwRimeEngine));
    if (!e) {
        if (errbuf) snprintf(errbuf, errlen, "内存不足");
        return NULL;
    }
    e->api = api;
    e->shared_dir = sw_strdup(shared_dir);
    e->user_dir = sw_strdup(user_dir);
    e->log_dir = sw_strdup(log_dir ? log_dir : user_dir);
    e->schema_id = sw_strdup(schema_id && schema_id[0] ? schema_id : "luna_pinyin");

    RIME_STRUCT(RimeTraits, traits);
    traits.shared_data_dir = e->shared_dir;
    traits.user_data_dir = e->user_dir;
    traits.log_dir = e->log_dir;
    traits.distribution_name = "SlimeWorks IME";
    traits.distribution_code_name = "SlimeWorksIME";
    traits.distribution_version = "0.1.0";
    traits.app_name = "rime.slimeworks";
    traits.min_log_level = 1;

    if (!g_initialized) {
        if (api->setup) api->setup(&traits);
        if (api->initialize) api->initialize(&traits);
        g_initialized = true;
        g_owner = true;
    }

    // 维护部署：构建 prism/table 等编译产物（首次或词库更新后较慢）。
    if (api->start_maintenance) {
        api->start_maintenance(True);
        if (api->is_maintenance_mode && api->is_maintenance_mode() && api->join_maintenance_thread) {
            api->join_maintenance_thread();
        }
    }

    if (api->create_session) {
        e->session = api->create_session();
    }
    if (e->session == 0) {
        if (errbuf) snprintf(errbuf, errlen, "RimeCreateSession 失败（词库配置可能损坏）");
        sw_rime_destroy(e);
        return NULL;
    }

    if (api->select_schema && e->schema_id && e->schema_id[0]) {
        if (!api->select_schema(e->session, e->schema_id)) {
            if (errbuf) snprintf(errbuf, errlen, "RimeSelectSchema(%s) 失败", e->schema_id);
            sw_rime_destroy(e);
            return NULL;
        }
    }
    e->ready = true;
    return e;
}

void sw_rime_destroy(SwRimeEngine* e) {
    if (!e) return;
    if (e->api) {
        if (e->session && e->api->destroy_session) {
            e->api->destroy_session(e->session);
        }
        e->session = 0;
        if (g_owner && e->api->finalize) {
            e->api->finalize();
            g_owner = false;
            g_initialized = false;
        }
    }
    free(e->shared_dir);
    free(e->user_dir);
    free(e->log_dir);
    free(e->schema_id);
    free(e);
}

bool sw_rime_is_ready(const SwRimeEngine* e) {
    return e && e->ready && e->api && e->session != 0;
}

bool sw_rime_process_key(SwRimeEngine* e, int keycode, int mask) {
    if (!sw_rime_is_ready(e) || !e->api->process_key) return false;
    return e->api->process_key(e->session, keycode, mask) ? true : false;
}

bool sw_rime_get_context(SwRimeEngine* e, SwRimeContextCallback cb, void* userdata) {
    if (!sw_rime_is_ready(e) || !e->api->get_context || !cb) return false;
    RIME_STRUCT(RimeContext, ctx);
    if (!e->api->get_context(e->session, &ctx)) return false;

    const char* preedit = ctx.composition.preedit ? ctx.composition.preedit : "";
    int cursor_pos = ctx.composition.cursor_pos;
    int page_no = ctx.menu.page_no;
    int page_size = ctx.menu.page_size;
    bool is_last_page = ctx.menu.is_last_page ? true : false;
    int highlighted = ctx.menu.highlighted_candidate_index;
    int count = ctx.menu.num_candidates;
    if (count < 0) count = 0;
    if (count > 64) count = 64;

    const char* texts[64];
    for (int i = 0; i < count; ++i) {
        texts[i] = ctx.menu.candidates[i].text ? ctx.menu.candidates[i].text : "";
    }
    const char* preview = ctx.commit_text_preview ? ctx.commit_text_preview : "";
    cb(userdata, preedit, cursor_pos, page_no, page_size, is_last_page, highlighted, texts, count, preview);

    if (e->api->free_context) e->api->free_context(&ctx);
    return true;
}

bool sw_rime_get_commit(SwRimeEngine* e, SwRimeCommitCallback cb, void* userdata) {
    if (!sw_rime_is_ready(e) || !e->api->get_commit || !cb) return false;
    RIME_STRUCT(RimeCommit, commit);
    if (!e->api->get_commit(e->session, &commit)) return false;
    if (commit.text) cb(userdata, commit.text);
    if (e->api->free_commit) e->api->free_commit(&commit);
    return true;
}

bool sw_rime_select_candidate_on_current_page(SwRimeEngine* e, int index) {
    if (!sw_rime_is_ready(e) || !e->api->select_candidate_on_current_page) return false;
    return e->api->select_candidate_on_current_page(e->session, (size_t)index) ? true : false;
}

bool sw_rime_change_page(SwRimeEngine* e, bool backward) {
    if (!sw_rime_is_ready(e) || !e->api->change_page) return false;
    return e->api->change_page(e->session, backward ? True : False) ? true : false;
}

bool sw_rime_commit_composition(SwRimeEngine* e) {
    if (!sw_rime_is_ready(e) || !e->api->commit_composition) return false;
    return e->api->commit_composition(e->session) ? true : false;
}

void sw_rime_clear_composition(SwRimeEngine* e) {
    if (!sw_rime_is_ready(e) || !e->api->clear_composition) return;
    e->api->clear_composition(e->session);
}

bool sw_rime_select_schema(SwRimeEngine* e, const char* schema_id) {
    if (!sw_rime_is_ready(e) || !e->api->select_schema || !schema_id) return false;
    return e->api->select_schema(e->session, schema_id) ? true : false;
}

bool sw_rime_get_ascii_mode(SwRimeEngine* e) {
    if (!sw_rime_is_ready(e) || !e->api->get_option) return false;
    return e->api->get_option(e->session, "ascii_mode") ? true : false;
}

void sw_rime_set_ascii_mode(SwRimeEngine* e, bool ascii) {
    if (!sw_rime_is_ready(e) || !e->api->set_option) return;
    e->api->set_option(e->session, "ascii_mode", ascii ? True : False);
}
