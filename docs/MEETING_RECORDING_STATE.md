# Meeting recording state

## Starting and opening a meeting

Double-tap Control–Option or choose **Workspace → Start Meeting**. The floating caption overlay shows the recording state, elapsed time, and the latest two lines. **Open transcript** brings the meeting into an existing Sting workspace tab on request. **Stop** saves the recording and leaves an option to open the saved transcript. Saved meetings are also available from **Workspace → Meetings**.

## Explicit user-visible state

The live bar follows the capture session owned by the current Sting process. A meeting in the workspace can outlive that process.

```mermaid
stateDiagram-v2
    [*] --> Ready
    Ready --> Connecting: Start or Resume
    Connecting --> Recording: Microphone ready
    Connecting --> Interrupted: Permission or input startup failed
    Recording --> Saving: Stop, Quit, or capture interrupted
    Saving --> Saved: Audio and meeting history committed
    Saving --> Interrupted: Saving failed
    Saved --> Connecting: Resume
    Interrupted --> Connecting: Resume the same meeting
    Recording --> Interrupted: Relaunch with a stale live projection
```

The meter shows recent input levels and rests on a short baseline during silence. Transcribing… belongs to an individual speaker turn. Recording · transcript delayed means the transcript pipeline degraded while capture continued. Available meeting audio can be played after capture ends, including when a workspace still shows an interrupted meeting. When Sting loads the workspace, it matches older meeting chats to saved history by meeting ID and restores Resume and any available audio. If the workspace holds the only transcript, Resume saves that transcript and appends the next recording to the same meeting.

## Internal asynchronous state

```mermaid
flowchart TD
    S[Capture session ID] --> M[Microphone and CAF writer]
    S --> P[Meeting view state]
    M --> Q[Captured audio on disk]
    M --> W[Input watchdog]
    W -->|Route change or stalled buffers| R[Try to recover input]
    R -->|Recovery exhausted| F[Stop and save partial audio]
    M --> A[Speaker worker and live preview]
    A -->|Exit, broken pipe, or ASR backlog| D[Report transcript delay]
    D --> P
    Q -->|Stop or Quit| F
    F --> H[Saved meeting history]
    A -->|Final report| H
```

Capture state, input failures, worker failures, and 30-second capture checkpoints go to the unified log. Checkpoints record elapsed audio and analysis progress. They contain no audio or transcript. A worker exit can interrupt transcription while the CAF writer continues to record.
