# Phone helper ownership

Reviewed against `4a6852f`. The phone provider owns the private functions in `Invoke-M365PhoneSignInAuthentication.ps1`. The public entry is `Connect-M365Portal`. No provider behavior or public parameters change.

* Remove `Get-M365PhoneSignInJsonResponseObject`. No production or test command passes a response to it. Its fallback parsing has no consumer contract to preserve. Wiring it into an existing parser would introduce a new interpretation of responses.
* Remove `Test-M365PhoneSignInRemoteNgcChallengeSent`. No caller consumes its verdict. The live provider already makes its own decisions. Substituting this unused predicate would change which evidence it accepts.

The introduction commit `ccd886d` contains only the definitions. The only subsequent references in code are their own help examples. The same holds in v0.1.0, v0.1.1 and v0.2.0. Neither name is exported or aliased. The recursive module loader loads the file, without registering individual helpers. The reviewed callback sites, documentation build, package scripts and MCP worker supply no indirect caller. The worker's two private bridge functions provide the counterexample to relying on module references alone.

Use the existing unresolved-call guard with each name in a disposable source copy. Compare the remaining function bodies, public exports, offline phone and wrapper tests and staged import. The provider maintainer should reopen only on evidence of an external dependency on these private names. Restore the corresponding definition from the parent if needed.
