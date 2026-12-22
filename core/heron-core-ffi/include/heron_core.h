/* Heron's shared core: one function that answers JSON requests.
 *
 * Request: {"op": "ai.pace", "input": {...}}. Answer: {"ok": <result>} or {"error": "<text>"}.
 * All text is UTF-8 and ends with a NUL. Every function can be called from any thread. */
#ifndef HERON_CORE_H
#define HERON_CORE_H

#ifdef __cplusplus
extern "C" {
#endif

/* Never NULL. Give the answer back to heron_core_free. */
char *heron_core_call(const char *request_utf8);

/* Frees an answer of heron_core_call. NULL is allowed. */
void heron_core_free(char *response);

/* The library's version. Static: do not free it. */
const char *heron_core_version(void);

#ifdef __cplusplus
}
#endif

#endif
