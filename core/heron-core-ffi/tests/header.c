/* Proves include/heron_core.h against the library: tests/header.rs compiles, links and runs it. */
#include "heron_core.h"

#include <stdio.h>
#include <string.h>

int main(void) {
    char *answer = heron_core_call("{\"op\":\"format.percent\",\"input\":{\"fraction\":0.234}}");
    int same = strcmp(answer, "{\"ok\":\"23%\"}") == 0;
    printf("%s %s\n", heron_core_version(), answer);
    heron_core_free(answer);
    heron_core_free(NULL);
    return same ? 0 : 1;
}
