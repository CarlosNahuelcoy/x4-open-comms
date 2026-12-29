/*
 * llm_bridge.dll: the bridge between X4's Lua and Windows for the Open Comms mod.
 *
 * The Lua of X4's interface has no network nor files, but it can load this DLL with
 * package.loadlib. Everything slow (HTTP) runs in its own threads: the game never freezes.
 *
 * Lua:
 *   local b = package.loadlib("extensions/betty_ai/llm_bridge.dll", "luaopen_llm_bridge")()
 *   b.hello()                                   -> "hello from the DLL", pid
 *   local id = b.request(method, url, headers, body)   -- headers: "K: V\r\nK2: V2"
 *   local status, body = b.poll(id)             -- nil while it is running;
 *                                               -- status 0 = network error (body = reason)
 */
#include <windows.h>
#include <winhttp.h>
#include <stdlib.h>
#include <string.h>

/* ---- Lua 5.1 / LuaJIT API (exported by the game's lua51_64.dll) ---- */
typedef struct lua_State lua_State;
typedef int (*lua_CFunction)(lua_State *L);
typedef struct luaL_Reg { const char *name; lua_CFunction func; } luaL_Reg;
__declspec(dllimport) void luaL_register(lua_State *L, const char *libname, const luaL_Reg *l);
__declspec(dllimport) void lua_pushstring(lua_State *L, const char *s);
__declspec(dllimport) void lua_pushlstring(lua_State *L, const char *s, size_t len);
__declspec(dllimport) void lua_pushinteger(lua_State *L, ptrdiff_t n);
__declspec(dllimport) void lua_pushnil(lua_State *L);
__declspec(dllimport) void lua_pushboolean(lua_State *L, int b);
__declspec(dllimport) const char *luaL_checklstring(lua_State *L, int narg, size_t *len);
__declspec(dllimport) const char *luaL_optlstring(lua_State *L, int narg, const char *def, size_t *len);
__declspec(dllimport) ptrdiff_t luaL_checkinteger(lua_State *L, int narg);

/* ---- Requests ---- */
#define MAX_REQ 64
typedef struct {
    int used;        /* slot in use */
    int done;        /* finished (its thread no longer touches it) */
    int orphan;      /* its Lua is gone (interface reloaded): freed when it finishes */
    int id;
    int status;      /* HTTP status, 0 = network error */
    char *result;    /* body of the answer, or the reason of the error */
    size_t resultLen;
    /* input (it belongs to the thread until it finishes) */
    wchar_t *method, *url, *headers;
    char *body;
    size_t bodyLen;
} Req;

static Req g_req[MAX_REQ];
static CRITICAL_SECTION g_lock;
static int g_nextId = 1;
static int g_lockReady = 0;

static wchar_t *to_wide(const char *s) {
    int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, NULL, 0);
    wchar_t *w = (wchar_t *)malloc(sizeof(wchar_t) * (n > 0 ? n : 1));
    if (n > 0) MultiByteToWideChar(CP_UTF8, 0, s, -1, w, n); else w[0] = 0;
    return w;
}

static void set_error(Req *r, const char *msg, DWORD code) {
    char buf[256];
    wsprintfA(buf, "%s (code %lu)", msg, (unsigned long)code);
    r->status = 0;
    r->resultLen = strlen(buf);
    r->result = (char *)malloc(r->resultLen + 1);
    memcpy(r->result, buf, r->resultLen + 1);
}

static DWORD WINAPI worker(LPVOID arg) {
    Req *r = (Req *)arg;
    HINTERNET ses = NULL, con = NULL, req = NULL;
    URL_COMPONENTS uc;
    wchar_t host[256], path[2048];
    char *out = NULL; size_t outLen = 0, cap = 0;

    memset(&uc, 0, sizeof(uc));
    uc.dwStructSize = sizeof(uc);
    uc.lpszHostName = host; uc.dwHostNameLength = 256;
    uc.lpszUrlPath = path;  uc.dwUrlPathLength = 2048;
    if (!WinHttpCrackUrl(r->url, 0, 0, &uc)) { set_error(r, "invalid URL", GetLastError()); goto fin; }

    ses = WinHttpOpen(L"OpenComms-X4/1.0", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                      WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!ses) { set_error(r, "WinHttpOpen failed", GetLastError()); goto fin; }
    WinHttpSetTimeouts(ses, 5000, 10000, 30000, 120000);

    con = WinHttpConnect(ses, host, uc.nPort, 0);
    if (!con) { set_error(r, "could not connect", GetLastError()); goto fin; }

    req = WinHttpOpenRequest(con, r->method, path, NULL, WINHTTP_NO_REFERER,
                             WINHTTP_DEFAULT_ACCEPT_TYPES,
                             uc.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0);
    if (!req) { set_error(r, "could not open the request", GetLastError()); goto fin; }

    if (!WinHttpSendRequest(req,
            (r->headers && r->headers[0]) ? r->headers : WINHTTP_NO_ADDITIONAL_HEADERS,
            (r->headers && r->headers[0]) ? (DWORD)-1L : 0,
            r->bodyLen ? r->body : WINHTTP_NO_REQUEST_DATA, (DWORD)r->bodyLen, (DWORD)r->bodyLen, 0)
        || !WinHttpReceiveResponse(req, NULL)) {
        set_error(r, "no answer from the server", GetLastError()); goto fin;
    }

    {
        DWORD status = 0, sz = sizeof(status);
        WinHttpQueryHeaders(req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                            WINHTTP_HEADER_NAME_BY_INDEX, &status, &sz, WINHTTP_NO_HEADER_INDEX);
        for (;;) {
            DWORD avail = 0, got = 0;
            if (!WinHttpQueryDataAvailable(req, &avail)) { set_error(r, "error reading the answer", GetLastError()); goto fin; }
            if (avail == 0) break;
            if (outLen + avail + 1 > cap) {
                cap = (outLen + avail + 1) * 2;
                out = (char *)realloc(out, cap);
            }
            if (!WinHttpReadData(req, out + outLen, avail, &got)) { set_error(r, "error reading the answer", GetLastError()); goto fin; }
            outLen += got;
        }
        if (!out) { out = (char *)malloc(1); }
        out[outLen] = 0;
        r->status = (int)status;
        r->result = out; r->resultLen = outLen; out = NULL;
    }

fin:
    if (out) free(out);
    if (req) WinHttpCloseHandle(req);
    if (con) WinHttpCloseHandle(con);
    if (ses) WinHttpCloseHandle(ses);
    free(r->method); free(r->url); free(r->headers); free(r->body);
    r->method = r->url = r->headers = NULL; r->body = NULL;
    EnterCriticalSection(&g_lock);
    r->done = 1;
    if (r->orphan) { free(r->result); r->result = NULL; r->used = 0; }
    LeaveCriticalSection(&g_lock);
    return 0;
}

/* b.request(method, url, headers, body) -> id */
static int l_request(lua_State *L) {
    size_t bodyLen = 0;
    const char *method = luaL_checklstring(L, 1, NULL);
    const char *url = luaL_checklstring(L, 2, NULL);
    const char *headers = luaL_optlstring(L, 3, "", NULL);
    const char *body = luaL_optlstring(L, 4, "", &bodyLen);
    Req *r = NULL;
    int i, id;
    HANDLE th;

    EnterCriticalSection(&g_lock);
    for (i = 0; i < MAX_REQ; i++) if (!g_req[i].used) { r = &g_req[i]; break; }
    if (r) { memset(r, 0, sizeof(*r)); r->used = 1; r->id = id = g_nextId++; }
    LeaveCriticalSection(&g_lock);
    if (!r) { lua_pushnil(L); lua_pushstring(L, "too many requests at once"); return 2; }

    r->method = to_wide(method);
    r->url = to_wide(url);
    r->headers = to_wide(headers);
    r->body = (char *)malloc(bodyLen + 1);
    memcpy(r->body, body, bodyLen); r->body[bodyLen] = 0;
    r->bodyLen = bodyLen;

    th = CreateThread(NULL, 0, worker, r, 0, NULL);
    if (!th) {
        free(r->method); free(r->url); free(r->headers); free(r->body);
        r->used = 0;
        lua_pushnil(L); lua_pushstring(L, "could not create the thread"); return 2;
    }
    CloseHandle(th);
    lua_pushinteger(L, id);
    return 1;
}

/* b.poll(id) -> nil (running) | status, body */
static int l_poll(lua_State *L) {
    int id = (int)luaL_checkinteger(L, 1), i;
    Req *r = NULL;
    EnterCriticalSection(&g_lock);
    for (i = 0; i < MAX_REQ; i++) if (g_req[i].used && g_req[i].id == id) { r = &g_req[i]; break; }
    if (r && !r->done) r = (Req *)1; /* still running */
    LeaveCriticalSection(&g_lock);
    if (r == NULL) { lua_pushinteger(L, 0); lua_pushstring(L, "unknown request"); return 2; }
    if (r == (Req *)1) { lua_pushnil(L); return 1; }
    lua_pushinteger(L, r->status);
    lua_pushlstring(L, r->result ? r->result : "", r->resultLen);
    free(r->result); r->result = NULL;
    EnterCriticalSection(&g_lock);
    r->used = 0;
    LeaveCriticalSection(&g_lock);
    return 2;
}

/* ---- Dynamic texts: write in the lines of OUR OWN pages of the text database ----
 *
 * X4.exe exports GetLocalizedText(page, id, default). Inside it does:
 *     mov rcx, [g_textdb] ; ... ; call TextDB_Lookup(db, page, id, variant) -> std::string*
 * We find those two addresses by reading the first bytes of the exported function
 * (so we do not depend on the fixed addresses of one build) and then write the
 * text inside the buffer the line already has (no memory is allocated, no code is touched).
 * Only the mod's pages (90100-90199) are allowed, and never beyond their capacity.
 */
typedef struct { union { char buf[16]; char *ptr; } u; size_t size; size_t cap; } MsvcString;
typedef MsvcString *(*TextLookupFn)(void *db, unsigned page, unsigned id, unsigned variant);

static int g_textInit = 0;          /* 0 = not searched, 1 = ready, -1 = not found */
static void **g_textDbPtr = NULL;
static TextLookupFn g_textLookup = NULL;
static char g_textErr[128] = "";

static int text_init(void) {
    unsigned char *f;
    int i;
    if (g_textInit) return g_textInit;
    g_textInit = -1;
    f = (unsigned char *)GetProcAddress(GetModuleHandleA(NULL), "GetLocalizedText");
    if (!f) { lstrcpyA(g_textErr, "GetLocalizedText is not exported"); return -1; }
    __try {
        /* look for:48 8B 0D <rel32>  ... 45 33 C9 ... E8 <rel32>   (within 40 bytes) */
        for (i = 0; i < 0x400 && g_textInit != 1; i++) {
            if (f[i] == 0x48 && f[i + 1] == 0x8B && f[i + 2] == 0x0D) {
                int j, sawXor = 0;
                unsigned char *dbAddr = f + i + 7 + *(int *)(f + i + 3);
                for (j = i + 7; j < i + 40; j++) {
                    if (f[j] == 0x45 && f[j + 1] == 0x33 && f[j + 2] == 0xC9) sawXor = 1;
                    if (sawXor && f[j] == 0xE8) {
                        g_textDbPtr = (void **)dbAddr;
                        g_textLookup = (TextLookupFn)(f + j + 5 + *(int *)(f + j + 1));
                        g_textInit = 1;
                        break;
                    }
                }
            }
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        g_textInit = -1;
    }
    if (g_textInit != 1) lstrcpyA(g_textErr, "GetLocalizedText pattern not recognised");
    return g_textInit;
}

static MsvcString *text_find(unsigned page, unsigned id) {
    MsvcString *s = NULL;
    if (text_init() != 1) return NULL;
    __try {
        void *db = *g_textDbPtr;
        if (db) s = g_textLookup(db, page, id, 0);
        if (s && (s->size > s->cap || s->cap > (1u << 20))) s = NULL; /* does not look like a string */
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        s = NULL;
    }
    return s;
}

/* b.settext(page, id, text) -> written, capacity   |  nil, reason */
static int l_settext(lua_State *L) {
    unsigned page = (unsigned)luaL_checkinteger(L, 1);
    unsigned id = (unsigned)luaL_checkinteger(L, 2);
    size_t len = 0, cap;
    const char *text = luaL_checklstring(L, 3, &len);
    MsvcString *s;
    char *dst;
    if (page < 90100 || page > 90199) { lua_pushnil(L); lua_pushstring(L, "page outside the mod's range"); return 2; }
    s = text_find(page, id);
    if (!s) { lua_pushnil(L); lua_pushstring(L, g_textInit == 1 ? "line not found" : g_textErr); return 2; }
    cap = s->cap;
    if (len > cap) {                         /* cut without splitting a UTF-8 character */
        len = cap;
        while (len > 0 && ((unsigned char)text[len] & 0xC0) == 0x80) len--;
    }
    __try {
        dst = cap >= 16 ? s->u.ptr : s->u.buf;
        memcpy(dst, text, len);
        dst[len] = 0;
        s->size = len;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        lua_pushnil(L); lua_pushstring(L, "write failed"); return 2;
    }
    lua_pushinteger(L, (ptrdiff_t)len);
    lua_pushinteger(L, (ptrdiff_t)cap);
    return 2;
}

/* b.gettext(page, id) -> raw text of the database | nil, reason  (any page, read only) */
static int l_gettext(lua_State *L) {
    unsigned page = (unsigned)luaL_checkinteger(L, 1);
    unsigned id = (unsigned)luaL_checkinteger(L, 2);
    MsvcString *s = text_find(page, id);
    if (!s) { lua_pushnil(L); lua_pushstring(L, g_textInit == 1 ? "line not found" : g_textErr); return 2; }
    __try {
        lua_pushlstring(L, s->cap >= 16 ? s->u.ptr : s->u.buf, s->size);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        lua_pushnil(L); lua_pushstring(L, "read failed"); return 2;
    }
    return 1;
}

/* ---- Helper processes (the voice engine): hidden, tied to the game, one JSON line per message ---- */
#define MAX_PROC 4
typedef struct {
    int used, alive;
    char key[32];                    /* name, to use it again after the interface reloads */
    HANDLE proc, inW, outR, thread;
    HANDLE job;                      /* the process and its children: they die with the game */
    HANDLE writer, wake;             /* its input is written from a thread: a busy engine must never stop the game */
    char *buf; size_t len, cap;      /* output not read yet (protected by g_lock) */
    char *in; size_t inLen, inCap;   /* input not sent yet (protected by g_lock) */
    int stop;
} Proc;
static Proc g_proc[MAX_PROC];

static DWORD WINAPI proc_writer(LPVOID arg) {
    Proc *p = (Proc *)arg;
    for (;;) {
        char *data; size_t n, at = 0; int stop;
        EnterCriticalSection(&g_lock);
        data = p->in; n = p->inLen; stop = p->stop;
        p->in = NULL; p->inLen = p->inCap = 0;
        LeaveCriticalSection(&g_lock);
        if (stop) { free(data); return 0; }
        if (!n) { free(data); WaitForSingleObject(p->wake, INFINITE); continue; }
        while (at < n) {
            DWORD put = 0, piece = n - at > 65536 ? 65536 : (DWORD)(n - at);
            if (!WriteFile(p->inW, data + at, piece, &put, NULL)) { free(data); return 0; }   /* it ended */
            at += put;
        }
        free(data);
    }
}

/* frees the slot of a process that has ended; 0 if it cannot be done yet */
static int proc_free(Proc *q) {
    EnterCriticalSection(&g_lock);
    q->stop = 1;
    LeaveCriticalSection(&g_lock);
    SetEvent(q->wake);
    if (q->writer && WaitForSingleObject(q->writer, 1000) != WAIT_OBJECT_0) return 0;
    if (q->thread && WaitForSingleObject(q->thread, 1000) != WAIT_OBJECT_0) return 0;
    if (q->writer) CloseHandle(q->writer);
    if (q->thread) CloseHandle(q->thread);
    CloseHandle(q->wake); CloseHandle(q->proc); CloseHandle(q->inW); CloseHandle(q->outR);
    if (q->job) CloseHandle(q->job);
    free(q->buf); free(q->in);
    memset(q, 0, sizeof(*q));
    return 1;
}

static DWORD WINAPI proc_reader(LPVOID arg) {
    Proc *p = (Proc *)arg;
    char tmp[4096];
    DWORD got;
    while (ReadFile(p->outR, tmp, sizeof(tmp), &got, NULL) && got > 0) {
        EnterCriticalSection(&g_lock);
        if (p->len + got + 1 > p->cap) {
            p->cap = (p->len + got + 1) * 2;
            p->buf = (char *)realloc(p->buf, p->cap);
        }
        memcpy(p->buf + p->len, tmp, got);
        p->len += got;
        LeaveCriticalSection(&g_lock);
    }
    EnterCriticalSection(&g_lock);
    p->alive = 0;
    LeaveCriticalSection(&g_lock);
    return 0;
}

/* b.spawn(cmdline, cwd, key) -> id, reused | nil, reason
 * With a key: if a process with that key is still running (from before the interface reloaded or a
 * save was loaded), it is returned, its unread output is dropped, and reused = 1. */
static int l_spawn(lua_State *L) {
    const char *cmd = luaL_checklstring(L, 1, NULL);
    const char *cwd = luaL_optlstring(L, 2, "", NULL);
    const char *key = luaL_optlstring(L, 3, "", NULL);
    SECURITY_ATTRIBUTES sa = { sizeof(sa), NULL, TRUE };
    HANDLE inR = NULL, inW = NULL, outR = NULL, outW = NULL, nul;
    STARTUPINFOW si; PROCESS_INFORMATION pi;
    wchar_t *wcmd, *wcwd;
    Proc *p = NULL; int i; BOOL ok;

    if (key[0]) {
        for (i = 0; i < MAX_PROC; i++) {
            Proc *q = &g_proc[i];
            if (q->used && q->alive && lstrcmpA(q->key, key) == 0) {
                EnterCriticalSection(&g_lock);
                q->len = 0;
                LeaveCriticalSection(&g_lock);
                lua_pushinteger(L, i + 1);
                lua_pushinteger(L, 1);
                return 2;
            }
        }
    }
    /* slots of ended processes are recycled */
    for (i = 0; i < MAX_PROC; i++) {
        Proc *q = &g_proc[i];
        if (q->used && !q->alive) proc_free(q);
    }
    for (i = 0; i < MAX_PROC; i++) if (!g_proc[i].used) { p = &g_proc[i]; break; }
    if (!p) { lua_pushnil(L); lua_pushstring(L, "too many processes"); return 2; }
    if (!CreatePipe(&inR, &inW, &sa, 0) || !CreatePipe(&outR, &outW, &sa, 0)) {
        if (inR) CloseHandle(inR);
        if (inW) CloseHandle(inW);
        lua_pushnil(L); lua_pushstring(L, "CreatePipe failed"); return 2;
    }
    SetHandleInformation(inW, HANDLE_FLAG_INHERIT, 0);
    SetHandleInformation(outR, HANDLE_FLAG_INHERIT, 0);
    nul = CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0, NULL);
    memset(&si, 0, sizeof(si)); si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW; si.wShowWindow = SW_HIDE;
    si.hStdInput = inR; si.hStdOutput = outW; si.hStdError = nul;   /* stderr is not kept */
    wcmd = to_wide(cmd); wcwd = to_wide(cwd);
    ok = CreateProcessW(NULL, wcmd, NULL, NULL, TRUE, CREATE_NO_WINDOW | CREATE_SUSPENDED, NULL,
                        wcwd[0] ? wcwd : NULL, &si, &pi);
    free(wcmd); free(wcwd);
    CloseHandle(inR); CloseHandle(outW); if (nul != INVALID_HANDLE_VALUE) CloseHandle(nul);
    if (!ok) {
        DWORD e = GetLastError();
        char msg[96];
        CloseHandle(inW); CloseHandle(outR);
        wsprintfA(msg, "could not start (code %lu)", (unsigned long)e);
        lua_pushnil(L); lua_pushstring(L, msg); return 2;
    }
    memset(p, 0, sizeof(*p));
    {
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION li;
        p->job = CreateJobObjectW(NULL, NULL);
        memset(&li, 0, sizeof(li));
        li.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE; /* it dies with the game */
        if (p->job) {
            SetInformationJobObject(p->job, JobObjectExtendedLimitInformation, &li, sizeof(li));
            AssignProcessToJobObject(p->job, pi.hProcess);
        }
    }
    ResumeThread(pi.hThread); CloseHandle(pi.hThread);
    p->wake = CreateEventW(NULL, FALSE, FALSE, NULL);
    p->used = 1; p->alive = 1; p->proc = pi.hProcess; p->inW = inW; p->outR = outR;
    lstrcpynA(p->key, key, sizeof(p->key));
    p->thread = CreateThread(NULL, 0, proc_reader, p, 0, NULL);
    p->writer = CreateThread(NULL, 0, proc_writer, p, 0, NULL);
    lua_pushinteger(L, i + 1);
    return 1;
}

/* b.stop(key) -> true if a process with that key was running: it and its children are closed */
static int l_stop(lua_State *L) {
    const char *key = luaL_checklstring(L, 1, NULL);
    int i, any = 0;
    for (i = 0; i < MAX_PROC; i++) {
        Proc *q = &g_proc[i];
        if (!q->used || !q->alive || lstrcmpA(q->key, key) != 0) continue;
        q->key[0] = 0;               /* not to be taken for a running one while it ends */
        if (!q->job || !TerminateJobObject(q->job, 0)) TerminateProcess(q->proc, 0);
        any = 1;
    }
    lua_pushboolean(L, any);
    return 1;
}

static Proc *get_proc(lua_State *L) {
    int i = (int)luaL_checkinteger(L, 1) - 1;
    return (i >= 0 && i < MAX_PROC && g_proc[i].used) ? &g_proc[i] : NULL;
}

/* b.send(id, line) -> true | nil, reason   (adds the line break; only queues it, never waits) */
static int l_send(lua_State *L) {
    Proc *p = get_proc(L);
    size_t len = 0;
    const char *s = luaL_checklstring(L, 2, &len);
    if (!p || !p->alive) { lua_pushnil(L); lua_pushstring(L, "the process is not running"); return 2; }
    EnterCriticalSection(&g_lock);
    if (p->inLen + len + 1 > p->inCap) {
        size_t cap = (p->inLen + len + 1) * 2;
        char *more = (char *)realloc(p->in, cap);
        if (!more) { LeaveCriticalSection(&g_lock); lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
        p->in = more; p->inCap = cap;
    }
    memcpy(p->in + p->inLen, s, len);
    p->inLen += len;
    p->in[p->inLen++] = '\n';
    LeaveCriticalSection(&g_lock);
    SetEvent(p->wake);
    lua_pushinteger(L, 1);
    return 1;
}

/* b.recv(id) -> line | nil (nothing yet) | nil, "ended" */
static int l_recv(lua_State *L) {
    Proc *p = get_proc(L);
    size_t k; int alive;
    if (!p) { lua_pushnil(L); lua_pushstring(L, "ended"); return 2; }
    EnterCriticalSection(&g_lock);
    alive = p->alive;
    for (k = 0; k < p->len; k++) if (p->buf[k] == '\n') break;
    if (k < p->len) {
        size_t n = k;
        if (n > 0 && p->buf[n - 1] == '\r') n--;
        lua_pushlstring(L, p->buf, n);
        memmove(p->buf, p->buf + k + 1, p->len - k - 1);
        p->len -= k + 1;
        LeaveCriticalSection(&g_lock);
        return 1;
    }
    LeaveCriticalSection(&g_lock);
    lua_pushnil(L);
    if (!alive) { lua_pushstring(L, "ended"); return 2; }
    return 1;
}

/* ---- Audio, files and folders ---- */
#include <mmsystem.h>
#include <shellapi.h>

/* b.play(wav) -> true   |  b.play() stops */
static int l_play(lua_State *L) {
    const char *path = luaL_optlstring(L, 1, "", NULL);
    BOOL ok;
    if (!path[0]) { PlaySoundW(NULL, NULL, 0); lua_pushinteger(L, 1); return 1; }
    {
        wchar_t *w = to_wide(path);
        ok = PlaySoundW(w, NULL, SND_FILENAME | SND_ASYNC | SND_NODEFAULT);
        free(w);
    }
    if (!ok) { lua_pushnil(L); lua_pushstring(L, "could not play"); return 2; }
    lua_pushinteger(L, 1);
    return 1;
}

/* b.readfile(path) -> content | nil, reason   (4 MB at most) */
static int l_readfile(lua_State *L) {
    wchar_t *w = to_wide(luaL_checklstring(L, 1, NULL));
    HANDLE f = CreateFileW(w, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
    DWORD size, got = 0; char *buf;
    free(w);
    if (f == INVALID_HANDLE_VALUE) { lua_pushnil(L); lua_pushstring(L, "does not exist"); return 2; }
    size = GetFileSize(f, NULL);
    if (size > (4u << 20)) { CloseHandle(f); lua_pushnil(L); lua_pushstring(L, "too big"); return 2; }
    buf = (char *)malloc(size + 1);
    ReadFile(f, buf, size, &got, NULL);
    CloseHandle(f);
    lua_pushlstring(L, buf, got);
    free(buf);
    return 1;
}

/* b.writefile(path, content) -> true | nil, reason  (only in the mod's temp and data folders) */
static int l_writefile(lua_State *L);

/* %LOCALAPPDATA%\BettyAI\ (created if missing): data that outlives a reinstall, such as the Player2 session */
static void data_dir(wchar_t *out) {
    DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", out, MAX_PATH - 16);
    if (n == 0 || n >= MAX_PATH - 16) { out[0] = 0; return; }
    lstrcatW(out, L"\\BettyAI\\");
    CreateDirectoryW(out, NULL);
}

static void push_utf8(lua_State *L, const wchar_t *w) {
    char out[MAX_PATH * 3]; int n, i;
    n = WideCharToMultiByte(CP_UTF8, 0, w, -1, out, sizeof(out), NULL, NULL);
    if (n <= 0) { lua_pushstring(L, ""); return; }
    for (i = 0; out[i]; i++) if (out[i] == '\\') out[i] = '/';
    lua_pushstring(L, out);
}

/* b.moddir() -> folder of this DLL (ends with /) */
static int l_moddir(lua_State *L) {
    HMODULE me = NULL; wchar_t path[MAX_PATH]; wchar_t *slash;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                       (LPCWSTR)l_moddir, &me);
    GetModuleFileNameW(me, path, MAX_PATH);
    slash = wcsrchr(path, L'\\');
    if (slash) slash[1] = 0;
    push_utf8(L, path);
    return 1;
}

/* b.tempdir() -> %TEMP%/betty_ai/ (created if missing) */
static int l_tempdir(lua_State *L) {
    wchar_t path[MAX_PATH];
    DWORD n = GetTempPathW(MAX_PATH - 16, path);
    if (n == 0 || n >= MAX_PATH - 16) { lua_pushnil(L); return 1; }
    lstrcatW(path, L"betty_ai\\");
    CreateDirectoryW(path, NULL);
    push_utf8(L, path);
    return 1;
}

static int l_writefile(lua_State *L) {
    size_t len = 0; DWORD put = 0;
    const char *path = luaL_checklstring(L, 1, NULL);
    const char *data = luaL_checklstring(L, 2, &len);
    wchar_t tmp[MAX_PATH], *w, *part; HANDLE f; int ok, i; size_t n;
    wchar_t ddir[MAX_PATH];
    { DWORD t = GetTempPathW(MAX_PATH - 16, tmp); if (t == 0 || t >= MAX_PATH - 16) tmp[0] = 0; else lstrcatW(tmp, L"betty_ai\\"); }
    data_dir(ddir);
    w = to_wide(path);
    { wchar_t *c; for (c = w; *c; c++) if (*c == L'/') *c = L'\\'; }
    n = wcslen(w);
    if (((!tmp[0] || _wcsnicmp(w, tmp, wcslen(tmp)) != 0) && (!ddir[0] || _wcsnicmp(w, ddir, wcslen(ddir)) != 0))
        || wcsstr(w, L"\\..\\") || (n >= 3 && lstrcmpW(w + n - 3, L"\\..") == 0)) {
        free(w); lua_pushnil(L); lua_pushstring(L, "only the mod's temp and data folders can be written"); return 2;
    }
    /* written apart and then renamed: if the game dies halfway or the disk is full, the old file is still whole */
    part = (wchar_t *)malloc((n + 5) * sizeof(wchar_t));
    lstrcpyW(part, w); lstrcatW(part, L".tmp");
    f = CreateFileW(part, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
    if (f == INVALID_HANDLE_VALUE) { free(w); free(part); lua_pushnil(L); lua_pushstring(L, "could not create"); return 2; }
    ok = WriteFile(f, data, (DWORD)len, &put, NULL) && put == (DWORD)len;
    CloseHandle(f);
    if (ok) {
        ok = 0;
        for (i = 0; i < 4 && !ok; i++) {     /* someone may be reading it at this very moment */
            if (i) Sleep(3);
            ok = MoveFileExW(part, w, MOVEFILE_REPLACE_EXISTING);
        }
    }
    if (!ok) DeleteFileW(part);
    free(w); free(part);
    if (!ok) { lua_pushnil(L); lua_pushstring(L, "could not write"); return 2; }
    lua_pushinteger(L, 1);
    return 1;
}

/* b.key(vk) -> true if the key (Windows virtual code) is down right now
 * and the window in front is the game's (so nothing happens while you use another program). */
static int l_key(lua_State *L) {
    int vk = (int)luaL_checkinteger(L, 1);
    DWORD pid = 0;
    HWND fg = GetForegroundWindow();
    if (vk <= 0 || vk > 255 || !fg) { lua_pushboolean(L, 0); return 1; }
    GetWindowThreadProcessId(fg, &pid);
    lua_pushboolean(L, pid == GetCurrentProcessId() && (GetAsyncKeyState(vk) & 0x8000) != 0);
    return 1;
}

/* b.datadir() -> %LOCALAPPDATA%/BettyAI/ */
static int l_datadir(lua_State *L) {
    wchar_t path[MAX_PATH];
    data_dir(path);
    if (!path[0]) { lua_pushnil(L); return 1; }
    push_utf8(L, path);
    return 1;
}

/* b.openurl(url) -> true | nil, reason   (https:// only, in the player's browser) */
static int l_openurl(lua_State *L) {
    const char *url = luaL_checklstring(L, 1, NULL);
    wchar_t *w; HINSTANCE r;
    if (_strnicmp(url, "https://", 8) != 0) { lua_pushnil(L); lua_pushstring(L, "https addresses only"); return 2; }
    w = to_wide(url);
    r = ShellExecuteW(NULL, L"open", w, NULL, NULL, SW_SHOWNORMAL);
    free(w);
    if ((INT_PTR)r <= 32) { lua_pushnil(L); lua_pushstring(L, "could not open the browser"); return 2; }
    lua_pushinteger(L, 1);
    return 1;
}

static int l_hello(lua_State *L) {
    lua_pushstring(L, "hello from the DLL");
    lua_pushinteger(L, (ptrdiff_t)GetCurrentProcessId());
    return 2;
}

/* b.exists(path) -> true | false */
static int l_exists(lua_State *L) {
    wchar_t *w = to_wide(luaL_checklstring(L, 1, NULL));
    lua_pushboolean(L, GetFileAttributesW(w) != INVALID_FILE_ATTRIBUTES);
    free(w);
    return 1;
}

/* b.folders(dir) -> names of its folders, one per line (looks for voice engines that are already installed).
 * With no argument: the fixed drives ("C:/", "D:/"...). Only names are read, never what is inside the files. */
static int l_folders(lua_State *L) {
    const char *dir = luaL_optlstring(L, 1, "", NULL);
    size_t len = 0, cap = 65536;
    char *out = (char *)malloc(cap);
    if (!dir[0]) {
        char d[] = "A:\\"; DWORD mask = GetLogicalDrives(); int i;
        for (i = 0; i < 26; i++) {
            d[0] = (char)('A' + i);
            if ((mask & (1u << i)) && GetDriveTypeA(d) == DRIVE_FIXED) { out[len++] = d[0]; out[len++] = ':'; out[len++] = '/'; out[len++] = '\n'; }
        }
    } else {
        WIN32_FIND_DATAW fd; HANDLE h;
        wchar_t *w = to_wide(dir), *pat = (wchar_t *)malloc((wcslen(w) + 3) * sizeof(wchar_t));
        lstrcpyW(pat, w); lstrcatW(pat, L"/*"); free(w);
        h = FindFirstFileW(pat, &fd);
        free(pat);
        if (h != INVALID_HANDLE_VALUE) {
            do {
                int n;
                if (!(fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) || fd.cFileName[0] == L'.' && (!fd.cFileName[1] || fd.cFileName[1] == L'.')) continue;
                if (cap - len < 4) break;
                n = WideCharToMultiByte(CP_UTF8, 0, fd.cFileName, -1, out + len, (int)(cap - len - 2), NULL, NULL);
                if (n <= 0) break;   /* full */
                len += n - 1; out[len++] = '\n';
            } while (FindNextFileW(h, &fd));
            FindClose(h);
        }
    }
    lua_pushlstring(L, out, len);
    free(out);
    return 1;
}

static const luaL_Reg funcs[] = {
    {"exists", l_exists}, {"folders", l_folders},
    {"hello", l_hello}, {"request", l_request}, {"poll", l_poll},
    {"settext", l_settext}, {"gettext", l_gettext},
    {"spawn", l_spawn}, {"stop", l_stop}, {"send", l_send}, {"recv", l_recv},
    {"play", l_play}, {"readfile", l_readfile}, {"writefile", l_writefile},
    {"moddir", l_moddir}, {"tempdir", l_tempdir}, {"datadir", l_datadir}, {"openurl", l_openurl}, {"key", l_key}, {NULL, NULL}
};

__declspec(dllexport) int luaopen_llm_bridge(lua_State *L) {
    int i;
    if (!g_lockReady) {
        HMODULE me;
        InitializeCriticalSection(&g_lock);
        g_lockReady = 1;
        /* The game restarts its Lua when a save loads or with /reloadui and would unload this DLL, but
         * our threads (HTTP, the reader of the voice engine) are still alive: it is pinned in memory. */
        GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                           (LPCWSTR)luaopen_llm_bridge, &me);
    } else {
        /* new Lua: nobody will collect the requests of the previous one */
        EnterCriticalSection(&g_lock);
        for (i = 0; i < MAX_REQ; i++) {
            if (!g_req[i].used) continue;
            if (g_req[i].done) { free(g_req[i].result); g_req[i].result = NULL; g_req[i].used = 0; }
            else g_req[i].orphan = 1;
        }
        LeaveCriticalSection(&g_lock);
    }
    luaL_register(L, "llm_bridge", funcs);
    return 1;
}
