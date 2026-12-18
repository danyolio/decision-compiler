import Foundation

enum MockDecisionProvider {
    private enum Domain {
        case design
        case coding
        case messaging
        case general
    }

    static func compile(transcript: String, context: CompiledContext? = nil) async -> CompilationResult {
        try? await Task.sleep(for: .milliseconds(850))
        return compileSync(transcript: transcript, context: context)
    }

    static func compileSync(transcript: String, context: CompiledContext? = nil) -> CompilationResult {
        let baseResult = baseCompileSync(transcript: transcript)
        guard let context, !context.isEmpty else {
            return baseResult
        }

        let sourceNames = context.sources.map(\.title).prefix(2).joined(separator: " + ")
        let contextNudge = DecisionNudge(
            id: "context_grounding",
            category: "Context Fit",
            question: "How strictly should this follow \(sourceNames)?",
            options: [
                DecisionOption(
                    id: "strict_match",
                    label: "Match Existing Patterns",
                    promptFragment: "strictly aligning with the existing patterns, naming, and constraints in \(sourceNames)"
                ),
                DecisionOption(
                    id: "targeted_extend",
                    label: "Extend With Tradeoffs",
                    promptFragment: "building on \(sourceNames) while flagging any risky assumptions or breaking edge cases"
                ),
                DecisionOption(
                    id: "challenge_spec",
                    label: "Challenge Assumptions",
                    promptFragment: "critically questioning weak assumptions in \(sourceNames) and proposing a cleaner alternative"
                )
            ],
            defaultOptionId: "strict_match"
        )

        var updatedDecisions = [contextNudge]
        updatedDecisions.append(contentsOf: baseResult.decisions.prefix(2))
        return CompilationResult(
            rawTranscript: baseResult.rawTranscript,
            inferredGoal: "\(baseResult.inferredGoal) (grounded in \(sourceNames))",
            missingInputs: baseResult.missingInputs,
            decisions: updatedDecisions
        )
    }

    private static func baseCompileSync(transcript: String) -> CompilationResult {
        let cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = cleaned.lowercased()

        switch detectDomain(lower) {
        case .design:
            let wordCount = cleaned.split(whereSeparator: \.isWhitespace).count
            let needsSubject = wordCount <= 5 && (
                lower.contains("image") ||
                lower.contains("picture") ||
                lower.contains("photo") ||
                lower.contains("illustration") ||
                lower.contains("poster") ||
                lower.contains("logo")
            )
            let missing: [MissingInputSlot] = needsSubject ? [
                MissingInputSlot(
                    id: "image_subject",
                    label: "Subject",
                    question: "What should the image be of?",
                    placeholder: "e.g., A cozy neon ramen shop in Tokyo",
                    promptPrefix: "depicting"
                )
            ] : []

            return CompilationResult(
                rawTranscript: cleaned,
                inferredGoal: "Create a visual asset for \"\(cleaned)\"",
                missingInputs: missing,
                decisions: [
                    DecisionNudge(
                        id: "format",
                        category: "Format",
                        question: "Where will this be published?",
                        options: [
                            DecisionOption(
                                id: "ig_story",
                                label: "IG Story (9:16)",
                                promptFragment: "formatted as a vertical 9:16 Instagram Story with safe margins for UI overlays"
                            ),
                            DecisionOption(
                                id: "square_post",
                                label: "Square Post (1:1)",
                                promptFragment: "sized as a 1:1 square social feed post with balanced center framing"
                            ),
                            DecisionOption(
                                id: "slide_16_9",
                                label: "Slide Deck (16:9)",
                                promptFragment: "laid out in a widescreen 16:9 presentation format for high readability"
                            )
                        ],
                        defaultOptionId: "ig_story"
                    ),
                    DecisionNudge(
                        id: "vibe",
                        category: "Vibe",
                        question: "What visual aesthetic fits best?",
                        options: [
                            DecisionOption(
                                id: "editorial_minimal",
                                label: "Minimal Editorial",
                                promptFragment: "using a clean, editorial aesthetic with generous whitespace, high-contrast typography, and restrained neutral tones"
                            ),
                            DecisionOption(
                                id: "bold_neon",
                                label: "Bold & Kinetic",
                                promptFragment: "with high-impact display typography, saturated accent gradients, and energetic visual contrast"
                            ),
                            DecisionOption(
                                id: "warm_organic",
                                label: "Warm Organic",
                                promptFragment: "featuring warm earthy colors, soft tactile textures, and approachable rounded typography"
                            )
                        ],
                        defaultOptionId: "editorial_minimal"
                    ),
                    DecisionNudge(
                        id: "focal",
                        category: "Focal Point",
                        question: "What should draw the eye first?",
                        options: [
                            DecisionOption(
                                id: "hero_headline",
                                label: "Hero Headline",
                                promptFragment: "anchored by an oversized 3-5 word headline at the top third of the frame"
                            ),
                            DecisionOption(
                                id: "product_shot",
                                label: "Product Visual",
                                promptFragment: "centered on a crisp hero visual or mockup with subtle drop depth and minimal supporting copy"
                            ),
                            DecisionOption(
                                id: "key_stat",
                                label: "Offer / Metric",
                                promptFragment: "leading with the headline number, date, or core offer in bold typographic hierarchy"
                            )
                        ],
                        defaultOptionId: "hero_headline"
                    ),
                    DecisionNudge(
                        id: "cta",
                        category: "Must-haves",
                        question: "What action or detail must appear?",
                        options: [
                            DecisionOption(
                                id: "cta_pill",
                                label: "Clear CTA Pill",
                                promptFragment: "including a high-contrast call-to-action pill button and concise date/location footer"
                            ),
                            DecisionOption(
                                id: "brand_lockup",
                                label: "Logo + Tagline",
                                promptFragment: "including a subtle brand logo lockup and short one-line value proposition"
                            ),
                            DecisionOption(
                                id: "no_clutter",
                                label: "Pure Visual Only",
                                promptFragment: "keeping copy ultra-minimal with no badges, stickers, or secondary clutter"
                            )
                        ],
                        defaultOptionId: "cta_pill"
                    )
                ]
            )

        case .coding:
            return CompilationResult(
                rawTranscript: cleaned,
                inferredGoal: "Implement a clean engineering solution for \"\(cleaned)\"",
                decisions: [
                    DecisionNudge(
                        id: "scope",
                        category: "Scope",
                        question: "How broad should the change be?",
                        options: [
                            DecisionOption(
                                id: "minimal_fix",
                                label: "Minimal Fix",
                                promptFragment: "take the smallest surgical change that resolves the issue without touching unrelated code"
                            ),
                            DecisionOption(
                                id: "clean_refactor",
                                label: "Clean Refactor",
                                promptFragment: "refactor the surrounding interface cleanly to eliminate duplication and improve readability"
                            ),
                            DecisionOption(
                                id: "full_feature",
                                label: "Full End-to-End",
                                promptFragment: "implement the complete end-to-end solution including edge-case handling and integration wiring"
                            )
                        ],
                        defaultOptionId: "minimal_fix"
                    ),
                    DecisionNudge(
                        id: "approach",
                        category: "Approach",
                        question: "What engineering tradeoff do you prefer?",
                        options: [
                            DecisionOption(
                                id: "idiomatic_std",
                                label: "Idiomatic & Simple",
                                promptFragment: "prefer standard-library primitives, clear types, and zero unnecessary dependencies"
                            ),
                            DecisionOption(
                                id: "resilient_typed",
                                label: "Strict & Defensive",
                                promptFragment: "enforce explicit validation, typed errors, and safe fallback paths"
                            ),
                            DecisionOption(
                                id: "perf_first",
                                label: "Latency Optimized",
                                promptFragment: "optimize for minimal allocations, low latency, and non-blocking async execution"
                            )
                        ],
                        defaultOptionId: "idiomatic_std"
                    ),
                    DecisionNudge(
                        id: "verification",
                        category: "Verification",
                        question: "What checks should be included?",
                        options: [
                            DecisionOption(
                                id: "unit_tests",
                                label: "Unit Tests",
                                promptFragment: "add focused unit tests covering both the happy path and failure edge cases"
                            ),
                            DecisionOption(
                                id: "run_existing",
                                label: "Verify Build & Suite",
                                promptFragment: "run the existing build and test suite to confirm zero regressions"
                            ),
                            DecisionOption(
                                id: "code_only",
                                label: "Code Only",
                                promptFragment: "deliver the code changes directly without scaffolding extra test files"
                            )
                        ],
                        defaultOptionId: "unit_tests"
                    ),
                    DecisionNudge(
                        id: "explanation",
                        category: "Explanation",
                        question: "How should the response be presented?",
                        options: [
                            DecisionOption(
                                id: "diff_summary",
                                label: "Concise Summary",
                                promptFragment: "summarize the root cause, key changes, and verification results in a few crisp bullet points"
                            ),
                            DecisionOption(
                                id: "walkthrough",
                                label: "Step Walkthrough",
                                promptFragment: "explain the architectural reasoning and tradeoffs step by step alongside the code"
                            ),
                            DecisionOption(
                                id: "patch_first",
                                label: "Patch First",
                                promptFragment: "lead directly with the final code diff and keep commentary under three sentences"
                            )
                        ],
                        defaultOptionId: "diff_summary"
                    )
                ]
            )

        case .messaging:
            return CompilationResult(
                rawTranscript: cleaned,
                inferredGoal: "Draft a clear message to handle \"\(cleaned)\"",
                decisions: [
                    DecisionNudge(
                        id: "tone",
                        category: "Tone",
                        question: "How should this sound?",
                        options: [
                            DecisionOption(
                                id: "warm_direct",
                                label: "Warm & Direct",
                                promptFragment: "written in a warm, respectful, and straightforward tone without corporate fluff"
                            ),
                            DecisionOption(
                                id: "exec_crisp",
                                label: "Executive Crisp",
                                promptFragment: "written in a confident, concise executive tone that respects the reader's time"
                            ),
                            DecisionOption(
                                id: "casual_friendly",
                                label: "Casual Slack",
                                promptFragment: "written in a relaxed, conversational teammate tone"
                            )
                        ],
                        defaultOptionId: "warm_direct"
                    ),
                    DecisionNudge(
                        id: "length",
                        category: "Length",
                        question: "How much detail is needed?",
                        options: [
                            DecisionOption(
                                id: "three_lines",
                                label: "3-Sentence Brief",
                                promptFragment: "kept tight at 2-4 sentences so it can be read in under 10 seconds"
                            ),
                            DecisionOption(
                                id: "structured_bullets",
                                label: "Scannable Bullets",
                                promptFragment: "structured with a one-line opener followed by 2-3 scannable bullet points"
                            ),
                            DecisionOption(
                                id: "thorough_context",
                                label: "Full Context",
                                promptFragment: "providing full background, rationale, and anticipated questions clearly"
                            )
                        ],
                        defaultOptionId: "three_lines"
                    ),
                    DecisionNudge(
                        id: "followup",
                        category: "Next Step",
                        question: "What should the recipient do next?",
                        options: [
                            DecisionOption(
                                id: "clear_ask",
                                label: "Specific Ask + Time",
                                promptFragment: "ending with one concrete request and a suggested deadline or time window"
                            ),
                            DecisionOption(
                                id: "decision_options",
                                label: "Offer 2 Options",
                                promptFragment: "giving the recipient two simple choices (A or B) to reply quickly"
                            ),
                            DecisionOption(
                                id: "fyi_only",
                                label: "FYI / No Action",
                                promptFragment: "making it explicit that this is informational only and no reply is required"
                            )
                        ],
                        defaultOptionId: "clear_ask"
                    ),
                    DecisionNudge(
                        id: "framing",
                        category: "Framing",
                        question: "What should the opener emphasize?",
                        options: [
                            DecisionOption(
                                id: "outcome_first",
                                label: "Bottom Line First",
                                promptFragment: "putting the main takeaway or ask in the very first sentence"
                            ),
                            DecisionOption(
                                id: "appreciation",
                                label: "Context & Thanks",
                                promptFragment: "opening with brief appreciation before transitioning to the main point"
                            ),
                            DecisionOption(
                                id: "align_goal",
                                label: "Shared Goal",
                                promptFragment: "framing the message around the shared outcome for both sides"
                            )
                        ],
                        defaultOptionId: "outcome_first"
                    )
                ]
            )

        case .general:
            return CompilationResult(
                rawTranscript: cleaned,
                inferredGoal: "Produce a structured, high-signal output for \"\(cleaned)\"",
                decisions: [
                    DecisionNudge(
                        id: "format",
                        category: "Format",
                        question: "What shape should the output take?",
                        options: [
                            DecisionOption(
                                id: "actionable_brief",
                                label: "Actionable Brief",
                                promptFragment: "structured as a tight executive brief with clear headings and concrete next steps"
                            ),
                            DecisionOption(
                                id: "step_checklist",
                                label: "Step Checklist",
                                promptFragment: "formatted as an ordered checklist ready to execute immediately"
                            ),
                            DecisionOption(
                                id: "options_matrix",
                                label: "Options Tradeoffs",
                                promptFragment: "organized into 2-3 clear options with pros, cons, and a recommended default"
                            )
                        ],
                        defaultOptionId: "actionable_brief"
                    ),
                    DecisionNudge(
                        id: "depth",
                        category: "Depth",
                        question: "How thorough should this be?",
                        options: [
                            DecisionOption(
                                id: "concise_high_signal",
                                label: "Tight & Punchy",
                                promptFragment: "prioritizing brevity and high-leverage signal over exhaustive detail"
                            ),
                            DecisionOption(
                                id: "comprehensive",
                                label: "Deep & Complete",
                                promptFragment: "covering nuances, assumptions, and concrete examples thoroughly"
                            ),
                            DecisionOption(
                                id: "first_draft",
                                label: "Fast Starting Draft",
                                promptFragment: "optimized as a practical v1 draft ready for quick iteration"
                            )
                        ],
                        defaultOptionId: "concise_high_signal"
                    ),
                    DecisionNudge(
                        id: "audience",
                        category: "Audience",
                        question: "Who is this ultimately for?",
                        options: [
                            DecisionOption(
                                id: "self_working",
                                label: "Personal Execution",
                                promptFragment: "tailored for direct personal execution with zero filler"
                            ),
                            DecisionOption(
                                id: "team_stakeholders",
                                label: "Team / Stakeholders",
                                promptFragment: "polished for sharing with teammates or stakeholders"
                            ),
                            DecisionOption(
                                id: "external_public",
                                label: "External Audience",
                                promptFragment: "crafted for an external reader who lacks internal context"
                            )
                        ],
                        defaultOptionId: "self_working"
                    ),
                    DecisionNudge(
                        id: "tone",
                        category: "Tone",
                        question: "What voice fits best?",
                        options: [
                            DecisionOption(
                                id: "crisp_practical",
                                label: "Crisp & Practical",
                                promptFragment: "using a clear, grounded, practical voice"
                            ),
                            DecisionOption(
                                id: "persuasive",
                                label: "Sharp & Persuasive",
                                promptFragment: "using an energetic, persuasive voice focused on outcomes"
                            ),
                            DecisionOption(
                                id: "analytical",
                                label: "Neutral Analytical",
                                promptFragment: "using an objective, evidence-driven analytical tone"
                            )
                        ],
                        defaultOptionId: "crisp_practical"
                    )
                ]
            )
        }
    }

    private static func detectDomain(_ lower: String) -> Domain {
        let designKeywords = [
            "canva", "post", "story", "poster", "flyer", "logo", "banner",
            "instagram", "ig ", "slide", "deck", "thumbnail", "promo",
            "launch", "design", "graphic", "ad ", "social", "carousel", "reel",
            "image", "picture", "photo", "illustration", "draw"
        ]
        if designKeywords.contains(where: { lower.contains($0) }) {
            return .design
        }

        let codingKeywords = [
            "code", "bug", "fix", "refactor", "api", "swift", "react",
            "function", "test", "pr ", "script", "sql", "endpoint",
            "component", "error", "crash", "debug", "query", "auth", "feature",
            "typescript", "python", "build"
        ]
        if codingKeywords.contains(where: { lower.contains($0) }) {
            return .coding
        }

        let messagingKeywords = [
            "email", "mail", "reply", "slack", "message", "text", "dm",
            "follow up", "followup", "pitch", "update", "apologize", "invite",
            "schedule", "client", "boss", "team", "note", "memo"
        ]
        if messagingKeywords.contains(where: { lower.contains($0) }) {
            return .messaging
        }

        return .general
    }

    static func compileDeeper(
        rawTranscript: String,
        currentPrompt: String,
        depth: Int,
        context: CompiledContext? = nil
    ) async -> CompilationResult {
        try? await Task.sleep(for: .milliseconds(650))
        return compileDeeperSync(rawTranscript: rawTranscript, currentPrompt: currentPrompt, depth: depth, context: context)
    }

    static func compileDeeperSync(
        rawTranscript: String,
        currentPrompt: String,
        depth: Int,
        context: CompiledContext? = nil
    ) -> CompilationResult {
        let cleaned = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = currentPrompt
            .split(separator: "\n", maxSplits: 1)
            .first
            .map(String.init) ?? "Refined brief for \"\(cleaned)\""

        let layer = (depth - 2) % 3
        switch layer {
        case 0:
            return CompilationResult(
                rawTranscript: cleaned,
                inferredGoal: firstLine,
                missingInputs: [],
                decisions: [
                    DecisionNudge(
                        id: "d\(depth)_lighting",
                        category: "Lighting & Mood",
                        question: "What lighting atmosphere fits best?",
                        options: [
                            DecisionOption(id: "golden", label: "Golden Hour", promptFragment: "bathed in warm golden-hour rim lighting"),
                            DecisionOption(id: "studio", label: "Crisp Studio", promptFragment: "lit with clean, balanced studio softbox lighting"),
                            DecisionOption(id: "moody", label: "Dramatic Noir", promptFragment: "with high-contrast moody chiaroscuro lighting")
                        ],
                        defaultOptionId: "golden"
                    ),
                    DecisionNudge(
                        id: "d\(depth)_palette",
                        category: "Color Palette",
                        question: "Which color temperature dominates?",
                        options: [
                            DecisionOption(id: "warm_earth", label: "Warm & Rich", promptFragment: "using a warm amber and terracotta palette"),
                            DecisionOption(id: "cool_slate", label: "Cool Slate", promptFragment: "using cool slate blues and crisp silver accents"),
                            DecisionOption(id: "vibrant_pop", label: "Vibrant Pop", promptFragment: "anchored by bold, saturated accent colors")
                        ],
                        defaultOptionId: "warm_earth"
                    ),
                    DecisionNudge(
                        id: "d\(depth)_detail",
                        category: "Detail Level",
                        question: "How dense should the composition be?",
                        options: [
                            DecisionOption(id: "clean_air", label: "Clean & Airy", promptFragment: "keeping generous negative space around the main subject"),
                            DecisionOption(id: "layered", label: "Richly Layered", promptFragment: "with layered foreground and background environmental storytelling"),
                            DecisionOption(id: "macro", label: "Tight Texture", promptFragment: "emphasizing crisp tactile surface micro-details")
                        ],
                        defaultOptionId: "clean_air"
                    )
                ]
            )
        case 1:
            return CompilationResult(
                rawTranscript: cleaned,
                inferredGoal: firstLine,
                missingInputs: [],
                decisions: [
                    DecisionNudge(
                        id: "d\(depth)_constraints",
                        category: "Constraints",
                        question: "What should strictly be avoided?",
                        options: [
                            DecisionOption(id: "no_clutter", label: "Zero Clutter", promptFragment: "avoiding watermarks, extra text artifacts, or busy background clutter"),
                            DecisionOption(id: "brand_safe", label: "Clean & Safe", promptFragment: "keeping proportions realistic and distortion-free"),
                            DecisionOption(id: "experimental", label: "Bold Liberties", promptFragment: "allowing stylized creative exaggeration over strict realism")
                        ],
                        defaultOptionId: "no_clutter"
                    ),
                    DecisionNudge(
                        id: "d\(depth)_pacing",
                        category: "Emphasis",
                        question: "Where does final emphasis sit?",
                        options: [
                            DecisionOption(id: "center_hero", label: "Center Hero", promptFragment: "placing crisp visual focus dead-center on the primary subject"),
                            DecisionOption(id: "rule_thirds", label: "Rule of Thirds", promptFragment: "using dynamic rule-of-thirds asymmetry for natural flow"),
                            DecisionOption(id: "depth_blur", label: "Shallow Bokeh", promptFragment: "isolating the subject with a shallow depth-of-field background blur")
                        ],
                        defaultOptionId: "rule_thirds"
                    ),
                    DecisionNudge(
                        id: "d\(depth)_polish",
                        category: "Finish",
                        question: "What finishing polish should apply?",
                        options: [
                            DecisionOption(id: "film_grain", label: "Subtle Film", promptFragment: "finished with subtle 35mm organic film grain"),
                            DecisionOption(id: "razor_sharp", label: "Razor Sharp", promptFragment: "rendered with ultra-clean, tack-sharp commercial clarity"),
                            DecisionOption(id: "soft_matte", label: "Soft Matte", promptFragment: "graded with a soft matte editorial finish")
                        ],
                        defaultOptionId: "razor_sharp"
                    )
                ]
            )
        default:
            return CompilationResult(
                rawTranscript: cleaned,
                inferredGoal: firstLine,
                missingInputs: [],
                decisions: [
                    DecisionNudge(
                        id: "d\(depth)_edge",
                        category: "Edge Cases (D\(depth))",
                        question: "How should ambiguities resolve?",
                        options: [
                            DecisionOption(id: "safe_default", label: "Safe & Polished", promptFragment: "resolving ambiguous details toward a clean, universally polished result"),
                            DecisionOption(id: "high_contrast", label: "High Contrast", promptFragment: "pushing contrast and visual punch whenever choices are open"),
                            DecisionOption(id: "minimalist", label: "Less Is More", promptFragment: "stripping away any secondary element that doesn't serve the core goal")
                        ],
                        defaultOptionId: "safe_default"
                    ),
                    DecisionNudge(
                        id: "d\(depth)_delivery",
                        category: "Delivery (D\(depth))",
                        question: "How should the output end?",
                        options: [
                            DecisionOption(id: "ready_use", label: "Ready to Use", promptFragment: "delivered immediately ready for direct production use"),
                            DecisionOption(id: "two_variants", label: "2 Variations", promptFragment: "providing two distinct variations to compare side by side"),
                            DecisionOption(id: "annotated", label: "With Rationale", promptFragment: "including a brief 1-line note explaining the key creative choices")
                        ],
                        defaultOptionId: "ready_use"
                    )
                ]
            )
        }
    }
}
