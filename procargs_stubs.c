/* Reads another process's argv on macOS for `j refresh`.

   macOS has no /proc, and `ps` joins arguments with spaces, so argument
   boundaries are lost. The KERN_PROCARGS2 sysctl returns the raw buffer the
   kernel keeps for the process. Refresh_plan.parse_procargs2 decodes it.
   On other platforms this returns "" and j reads /proc/<pid>/cmdline. */

#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>

#ifdef __APPLE__
#include <stdlib.h>
#include <sys/sysctl.h>
#include <sys/types.h>
#endif

CAMLprim value j_procargs2(value vpid)
{
  CAMLparam1(vpid);
  CAMLlocal1(result);
#ifdef __APPLE__
  int argmax = 0;
  size_t size = sizeof(argmax);
  int argmax_mib[2] = {CTL_KERN, KERN_ARGMAX};
  if (sysctl(argmax_mib, 2, &argmax, &size, NULL, 0) != 0 || argmax <= 0)
    CAMLreturn(caml_copy_string(""));

  char *buf = malloc((size_t)argmax);
  if (buf == NULL)
    CAMLreturn(caml_copy_string(""));

  int mib[3] = {CTL_KERN, KERN_PROCARGS2, Int_val(vpid)};
  size_t len = (size_t)argmax;
  if (sysctl(mib, 3, buf, &len, NULL, 0) != 0) {
    free(buf);
    CAMLreturn(caml_copy_string(""));
  }
  result = caml_alloc_initialized_string(len, buf);
  free(buf);
  CAMLreturn(result);
#else
  (void)vpid;
  result = caml_copy_string("");
  CAMLreturn(result);
#endif
}
