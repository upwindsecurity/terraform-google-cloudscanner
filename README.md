# Terraform Modules for Cloud Scanner on Google Cloud

[![Terraform](https://img.shields.io/badge/terraform-%235835CC.svg?style=for-the-badge&logo=terraform&logoColor=white)](https://www.terraform.io/)
[![Google Cloud](https://img.shields.io/badge/Google%20Cloud-%234285F4.svg?style=for-the-badge&logo=google-cloud&logoColor=white)](https://cloud.google.com/)
[![GitHub Actions](https://img.shields.io/badge/github%20actions-%232671E5.svg?style=for-the-badge&logo=githubactions&logoColor=white)](https://github.com/features/actions)
[![License: Apache 2.0](https://img.shields.io/badge/License-Apache%202.0-blue.svg?style=for-the-badge)](https://opensource.org/licenses/Apache-2.0)

A comprehensive collection of Terraform modules for deploying Upwind Cloud Scanner infrastructure on Google Cloud.

Upwind Cloud Scanner provides automated security scanning and monitoring capabilities for your Google Cloud resources
with enterprise-grade scalability and reliability.

## Modules

This repository contains the following Terraform modules:

- [modules/main/](./modules/main/) - Core Cloud Scanner module with complete infrastructure setup
- [modules/network/](./modules/network/) - Per-project network shared by every outpost scanner in the project and its jobs
- [modules/jobs/](./modules/jobs/) - Per-project scaler and cleaner (Cloud Run jobs + Scheduler jobs) for every scanner in the project
- [modules/scaler/](./modules/scaler/) - Deprecated, use modules/jobs
- [modules/cleaner/](./modules/cleaner/) - Deprecated, use modules/jobs

## Examples

A complete usage example is available in the [examples](./examples/) directory:

- [examples/basic/](./examples/basic/) - Basic Cloud Scanner deployment with minimal configuration

## Contributing

We welcome contributions! Please see our [CONTRIBUTING.md](./CONTRIBUTING.md) guide for details on:

- Development setup and workflows
- Testing procedures
- Code standards and best practices
- How to add new submodules

For bug reports and feature requests, please use
[GitHub Issues](https://github.com/upwindsecurity/terraform-google-cloudscanner/issues).

## Versioning

We use [Semantic Versioning](http://semver.org/) for releases. For the versions
available, see the [tags on this repository](https://github.com/upwindsecurity/terraform-google-cloudscanner/tags).

## License

This project is licensed under the Apache License 2.0. See the [LICENSE](LICENSE) file for details.

## Support

- [Documentation](https://docs.upwind.io)
- [Issues](https://github.com/upwindsecurity/terraform-google-cloudscanner/issues)
- [Contributing Guide](./CONTRIBUTING.md)

<!-- BEGIN_TF_DOCS -->



## Requirements

No requirements.

## Providers

No providers.

## Modules

No modules.

## Resources

No resources.

## Inputs

No inputs.

## Outputs

No outputs.
<!-- END_TF_DOCS -->
