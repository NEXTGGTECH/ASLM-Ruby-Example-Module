# Example Ruby Module

This module a reference ASLM API for defining settings, publishing a download catalog, receiving the ASLM theme and locale, and communicating with other modules

## Links
- **[ASLM](https://github.com/NEXTGGTECH/ASLM)**
- **[ASLM Docs](https://aslm.nextggtech.com/docs/)**
- [ASLM-Python-Example-Module](https://github.com/NEXTGGTECH/ASLM-Python-Example-Module)
- [ASLM-NodeJS-Example-Module](https://github.com/NEXTGGTECH/ASLM-NodeJS-Example-Module)
- [ASLM-Ruby-Example-Module [this module]](https://github.com/NEXTGGTECH/ASLM-Ruby-Example-Module)

## ASLM API

| API | Version | Usage |
| --- | --- | --- |
| Modules API | v2 | Module manifest schema (`fileVersion`) |
| Engines API | v2 | Module-provided `ruby-runtime` |
| Downloads Bridge | v1 | Catalog requests and responses over JSON stdin/stdout |
| Module Interop | v1 | HTTP API for module discovery, ports, and startup |

## Supported platforms

| OS | ARCH |
| --- | --- |
| Windows | AMD64/ARM64 |
| MacOS | AMD64/ARM64 |
| Linux | AMD64 |

## License

This project is licensed under the [MIT License](LICENSE.md).
