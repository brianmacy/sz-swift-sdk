// Umbrella header for the Senzing v5 session C API.
//
// libSzEnvironment.h initializes the process-wide runtime and reports every
// v5 error (one thread-local last exception); libSzSession.h opens a session on
// one repository. The engine, config-manager and diagnostic functions take the
// session handle first; the config and product functions are process-level.
// libSzError.h names the error category of a native error code. Results are
// the structs of the helper header, whose response buffers are
// released with SzHelper_free. libSzLogging.h provides the process-wide
// logging callbacks and default sink.
#ifndef CSENZING_H
#define CSENZING_H

#include <libSzEnvironment.h>
#include <libSzSession.h>
#include <libSzEngine.h>
#include <libSzConfig.h>
#include <libSzConfigManager.h>
#include <libSzDiagnostic.h>
#include <libSzError.h>
#include <libSzLogging.h>
#include <libSzProduct.h>
#include <szhelpers/SzLang_helpers.h>

#endif  // CSENZING_H
