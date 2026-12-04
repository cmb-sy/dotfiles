export type Step = { state: 'done' | 'now' | 'next'; text: string }
export type Flow = { title: string; steps: Step[] }

declare module 'claude-code' {
  interface PluginState {
    progress: { flow: Shaped<Flow> }
  }
}
