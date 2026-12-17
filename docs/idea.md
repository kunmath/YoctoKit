# YoctoKit --- Product Idea & Architecture Baseline

> **Purpose:** This document captures the product intent and agreed
> high-level direction for YoctoKit. It is the baseline context for
> coding agents (such as Codex) and contributors. When implementation
> details are not specified here, prefer simple, standard Yocto
> practices and preserve the principles in this document rather than
> inventing product constraints.

## 1. What we are building

**YoctoKit helps developers build their own embedded Linux systems
without needing to become Yocto experts first.**

Yocto is powerful and flexible, but getting a reliable project started
and maintaining its build setup can involve a steep learning curve:
understanding layers, recipes, machine and distro configuration, image
composition, build environments, and the relationships between them.

YoctoKit aims to make that experience approachable. A developer should
be able to describe the embedded Linux system they want, and use an
AI-assisted workflow to create, configure, and build a conventional
Yocto project.

The goal is not to hide Yocto permanently or replace it with a
proprietary abstraction. The goal is to make the initial complexity
manageable while leaving the developer with a real, understandable,
standard Yocto project.

## 2. Product proposition

-   **Make embedded Linux more accessible:** developers should be able
    to get started without deep prior Yocto knowledge.
-   **Turn intent into a working project:** an agent helps translate a
    developer's requirements into the appropriate project configuration
    and changes.
-   **Make the workflow reliable and repeatable:** provide a known-good
    foundation, clear conventions, and reproducible build workflows.
-   **Keep the result in the customer's hands:** the customer owns the
    source, configuration, build process, and resulting Linux system.

YoctoKit is intended as a service/tooling solution that helps a customer
establish and use this workflow quickly and reliably. It is not a hosted
build service that takes ownership of the customer's builds, nor a
managed Linux distribution that dictates the customer's product choices.

## 3. Guiding principles

### Customer ownership is fundamental

A customer must remain in control of their embedded Linux product. They
should own and be able to modify:

-   Their project repository and source code
-   Their machine and hardware configuration
-   Their distribution and image configuration
-   Their kernel, bootloader, packages, and system services
-   Their security, update, storage, and partitioning decisions
-   Their build environment and build outputs

The customer should be able to continue building and maintaining the
project using normal Yocto tools and knowledge, even without YoctoKit.

### Do not create another locked-down distribution

YoctoKit must not become a new opinionated distribution that locks
customers into a fixed set of choices. It should provide a useful
starting point and reusable capabilities, not make product decisions on
the customer's behalf.

Use standard Yocto and OpenEmbedded mechanisms wherever possible. Avoid
introducing mandatory YoctoKit-specific runtime components, image
formats, update systems, or build dependencies.

### Prefer convention and composability

Generated projects should look and behave like ordinary Yocto projects.
Keep the foundation small, features opt-in, and customer customizations
straightforward. Prefer upstream mechanisms and additive changes over
invasive modifications.

### Agents should do the implementation work

The intended experience is agent-led: the agent receives the user's
intent, determines an appropriate implementation, makes the required
project changes, and helps run and diagnose builds. The agent should
have broad autonomy within the customer's project, while respecting the
customer's requirements and preserving their ownership.

The system should give agents a predictable, documented environment to
work in rather than relying on hidden state or proprietary behavior.

## 4. Agreed high-level architecture

The architecture has three conceptual parts:

1.  **A reusable YoctoKit foundation** --- a small, maintained starting
    point for a Yocto project.
2.  **A customer-owned Yocto project** --- the actual project, where the
    customer's hardware, distro, image, and product decisions live.
3.  **An agent-assisted workflow** --- the interface that understands
    user intent and makes changes in the customer-owned project.

### 4.1 Reusable foundation

The shared foundation is based on **KAS** and the **Yocto Project
Wrynose release** as the initial baseline.

The foundation should provide the minimum structure and conventions
needed to start a project reliably. It should not prescribe the
customer's final product architecture.

Agreed direction:

-   Use a **single YoctoKit layer**, named `meta-yoctokit`, as the
    shared layer boundary.
-   Keep the base KAS configuration minimal and composable.
-   Provide optional feature configuration that customers can include
    when needed.
-   Pin layer and source revisions so a project can be reproduced.
-   Keep customer-specific configuration and customizations in the
    customer's project, not hidden inside the shared foundation.

### 4.2 Customer project and configuration

The customer's project remains the authority for the build.

The customer should own the top-level KAS configuration. YoctoKit
supplies a base that the customer can include and extend, rather than
taking over the complete configuration.

Features should be enabled through two complementary mechanisms:

-   **KAS configuration:** for selecting and composing layers,
    repositories, and build configuration.
-   **BitBake configuration and metadata:** for functionality that
    belongs inside the Yocto build itself, using normal Yocto
    mechanisms.

This dual approach keeps project composition clear while allowing
build-level features to be expressed where Yocto expects them.

The foundation should be additive and easy to override. Customer choices
must take precedence. Standard Yocto mechanisms should remain visible
and usable.

### 4.3 Agent-assisted workflow

The agent is responsible for helping the developer move from a
high-level request to concrete project changes.

At a high level, the agent should be able to:

-   Understand the target device, intended product, and user
    requirements.
-   Inspect the existing project before making changes.
-   Decide which standard Yocto mechanisms and optional capabilities are
    appropriate.
-   Create or update project configuration, layers, recipes, and
    supporting files as needed.
-   Run the documented build workflow.
-   Inspect errors and logs, diagnose problems, and iterate on fixes.
-   Explain the important changes and leave the project in a state the
    customer can own and maintain.

The agent should operate on the customer's project rather than on a
remote or opaque YoctoKit-owned build. Its work should be reviewable in
normal source control.

### 4.4 Build environment

The build workflow should be reproducible and approachable.
Container-based environments may be provided as an option to reduce host
setup friction, but containers should not become a mandatory product
dependency if a customer prefers to build directly on a supported Linux
host.

Build commands and project conventions should be stable and easy for
both people and agents to discover. Build state should be isolated
appropriately between separate worktrees or projects, while expensive
reusable downloads and shared-state caches can be reused where safe.

## 5. What YoctoKit is --- and is not

  -----------------------------------------------------------------------
  YoctoKit is                         YoctoKit is not
  ----------------------------------- -----------------------------------
  A way to make Yocto approachable    A replacement for Yocto or
  through agent-assisted development  OpenEmbedded

  A reusable, minimal project         A fixed, opinionated embedded Linux
  foundation                          distribution

  A way to generate and maintain      A hosted service that owns or
  customer-owned Yocto projects       operates customer builds

  A set of conventions and optional   A mandatory proprietary runtime or
  capabilities                        update framework

  A workflow that uses standard Yocto A reason to hide or fork standard
  tools                               Yocto behavior
  -----------------------------------------------------------------------

## 6. Important implementation boundaries

Coding agents and contributors should preserve these boundaries:

1.  **Do not move ownership away from the customer.** The resulting
    project must be independently usable.
2.  **Do not make optional features mandatory.** A minimal project
    should remain minimal.
3.  **Do not impose product-level choices.** Hardware, distro, image,
    kernel, security, and update decisions belong to the customer.
4.  **Do not invent a parallel build system.** KAS and BitBake remain
    the build and configuration foundations.
5.  **Do not hide configuration.** Important choices should be
    represented in ordinary project files and be reviewable.
6.  **Do not make YoctoKit a runtime dependency by default.** The built
    product should not need YoctoKit to boot or operate.
7.  **Prefer standard mechanisms and upstream changes.** Use normal
    recipes, appends, configuration, and layer composition; avoid
    unnecessary forks or invasive patches.
8.  **Make agent workflows explicit.** Provide stable commands, clear
    project instructions, and discoverable documentation so different
    coding agents can work consistently.

## 7. Current agreed decisions

  -----------------------------------------------------------------------
  Area                                Current decision
  ----------------------------------- -----------------------------------
  Working product name                **YoctoKit**

  Core proposition                    Help developers build their own
                                      embedded Linux without requiring
                                      deep Yocto expertise

  Product model                       A service/tooling solution that
                                      helps customers establish and use
                                      the workflow; customers own their
                                      builds

  Build foundation                    KAS

  Initial Yocto baseline              Wrynose

  Shared layer strategy               One `meta-yoctokit` layer

  Distribution strategy               Single shared YoctoKit
                                      distribution/foundation strategy,
                                      without imposing a customer
                                      distribution choice

  Feature strategy                    Both KAS-level composition and
                                      BitBake-level
                                      configuration/metadata

  Release strategy                    Baseline-based: maintain a known
                                      baseline that customer projects can
                                      build upon

  Configuration ownership             Customer owns the top-level KAS
                                      configuration and product decisions

  Agent model                         Agent-led, with broad autonomy to
                                      implement the user's intent in the
                                      customer project

  Customer lock-in                    Explicitly avoid it
  -----------------------------------------------------------------------

## 8. What success looks like

A developer with an embedded Linux product idea should be able to start
with YoctoKit, describe their hardware and requirements, and get to a
functioning, reproducible Yocto project without first mastering the full
Yocto learning curve.

The resulting project should be:

-   A normal, customer-owned Yocto project
-   Understandable and editable by a human developer
-   Buildable with standard Yocto, KAS, and BitBake workflows
-   Reproducible from pinned sources and documented commands
-   Extendable without fighting YoctoKit assumptions
-   Maintainable even if the customer stops using YoctoKit

**The central promise: YoctoKit makes getting started with embedded
Linux easier, without taking away the freedom and ownership that make
Yocto valuable.**

## 9. Open for future design

This document intentionally captures the agreed product direction and
high-level architecture, not every implementation detail. The following
can be designed as the project evolves, provided they remain consistent
with the principles above:

-   Exact user experience and agent interaction model
-   Supported boards, architectures, and hardware discovery approach
-   The initial set of optional feature fragments
-   How project templates and upgrades between baseline versions are
    presented
-   Build diagnostics, validation, and testing strategy
-   Packaging, distribution, and commercial/service delivery model

When making these decisions, optimize for customer ownership, standard
Yocto compatibility, minimal mandatory assumptions, and a reliable agent
workflow.
