# ADR-002 — Feature-first modular monolith

**Status:** Accepted for the project foundation  
**Recorded:** 20 November 2026

## Context

The initial viewer will need features with different dependencies and platform capabilities. Porta should preserve a common experience and keep the project easy to learn while allowing the app to grow into a workspace.

## Decision

Organize one deployable Flutter application by feature. A feature owns its UI and behavior. Use shared contracts where multiple features need the same behavior, and isolate file access and native renderer integrations behind adapters. Keep core viewing independent of a backend and user account.

A top-level layer-first structure would spread even a small viewer across many folders. Separate services or separately installed modules add deployment and coordination overhead. Feature-first organization gives each initial viewer a clear home while permitting internal layers when its size warrants them.

## Consequences and follow-up

Feature boundaries and platform capabilities must remain explicit. Introduce shared abstractions when a second concrete use justifies them. The exact folders, file descriptor contract, session lifetime, routing, and persistence choices are proposed in [Architecture](../ARCHITECTURE.md) and will be refined against actual implementation. Renderer replacement and distinct platform adapters are supported by the design. Runtime plugins and a backend would require separate decisions.
