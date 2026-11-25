import React, { useState } from 'react';
import {
  GraduationCap,
  ChevronLeft,
  ChevronRight,
  Sparkles,
  ArrowRight,
  Layers,
  HelpCircle,
  X,
  Play,
  RotateCcw,
} from 'lucide-react';
import { LearningJourney, LearningJourneyStep, SchemaGraph } from '../../types/visualizer';

interface JourneyWalkthroughProps {
  journeys: LearningJourney[];
  activeJourneyId: string;
  onSelectJourney: (id: string) => void;
  currentStepIndex: number;
  onStepChange: (index: number) => void;
  onClose: () => void;
  schema: SchemaGraph;
}

export const JourneyWalkthrough: React.FC<JourneyWalkthroughProps> = ({
  journeys,
  activeJourneyId,
  onSelectJourney,
  currentStepIndex,
  onStepChange,
  onClose,
  schema,
}) => {
  const currentJourney = journeys.find((j) => j.id === activeJourneyId) || journeys[0];
  const currentStep = currentJourney?.steps[currentStepIndex] || currentJourney?.steps[0];
  const tableMeta = schema.tables.find((t) => t.tableName === currentStep?.table);

  return (
    <div className="absolute top-14 left-0 right-0 z-30 bg-gradient-to-r from-amber-950/90 via-slate-900/95 to-slate-900/90 border-b border-amber-500/40 backdrop-blur-xl shadow-2xl p-3 text-slate-100 animate-in slide-in-from-top duration-200">
      <div className="max-w-7xl mx-auto flex flex-col md:flex-row md:items-center justify-between gap-3">
        {/* Left: Journey Selector & Status */}
        <div className="flex items-center space-x-3">
          <div className="w-10 h-10 rounded-xl bg-amber-500/20 border border-amber-500/40 flex items-center justify-center shrink-0">
            <GraduationCap className="w-5 h-5 text-amber-400" />
          </div>

          <div>
            <div className="flex items-center space-x-2">
              <span className="text-[10px] uppercase font-mono font-bold px-2 py-0.5 rounded bg-amber-500/20 text-amber-300 border border-amber-500/30">
                Interactive Learning Tour
              </span>
              <span className="text-xs text-slate-400 font-mono">
                Step {currentStepIndex + 1} of {currentJourney.steps.length}
              </span>
            </div>

            {/* Journey Selector Dropdown */}
            <select
              value={activeJourneyId}
              onChange={(e) => {
                onSelectJourney(e.target.value);
                onStepChange(0);
              }}
              className="mt-1 bg-slate-900/90 border border-amber-500/30 text-amber-200 text-xs font-semibold rounded-lg px-2 py-1 focus:outline-none cursor-pointer"
            >
              {journeys.map((j) => (
                <option key={j.id} value={j.id}>
                  {j.title}
                </option>
              ))}
            </select>
          </div>
        </div>

        {/* Center: Current Step Explanation Story */}
        <div className="flex-1 bg-slate-950/60 border border-amber-500/20 rounded-xl p-3 text-xs">
          <div className="flex items-center justify-between mb-1">
            <div className="flex items-center space-x-2">
              <span className="font-bold text-amber-300 text-sm">{currentStep.title}</span>
              <span className="text-[11px] font-mono px-1.5 py-0.5 rounded bg-slate-900 text-cyan-300 border border-cyan-800/50">
                Table: {currentStep.table} ({tableMeta?.friendlyName})
              </span>
            </div>
            <span className="text-[10px] text-slate-400 italic hidden lg:inline">
              ⚡ Action: {currentStep.action}
            </span>
          </div>

          <p className="text-slate-200 leading-relaxed font-sans text-[13px]">{currentStep.story}</p>

          <div className="mt-2 pt-1.5 border-t border-slate-800/80 flex items-center justify-between text-[11px] text-slate-400">
            <div>
              <span className="text-amber-400 font-semibold">Why this happens: </span>
              <span>{currentStep.why}</span>
            </div>
          </div>
        </div>

        {/* Right: Step Navigation Controls */}
        <div className="flex items-center space-x-2 shrink-0">
          <button
            onClick={() => onStepChange(Math.max(0, currentStepIndex - 1))}
            disabled={currentStepIndex <= 0}
            className="flex items-center space-x-1 px-3 py-2 rounded-lg bg-slate-900 border border-slate-800 text-slate-300 hover:text-white disabled:opacity-30 disabled:pointer-events-none text-xs font-medium transition-colors"
          >
            <ChevronLeft className="w-4 h-4" />
            <span>Previous</span>
          </button>

          <button
            onClick={() =>
              onStepChange(Math.min(currentJourney.steps.length - 1, currentStepIndex + 1))
            }
            disabled={currentStepIndex >= currentJourney.steps.length - 1}
            className="flex items-center space-x-1 px-4 py-2 rounded-lg bg-amber-500 hover:bg-amber-400 text-slate-950 font-bold text-xs disabled:opacity-30 disabled:pointer-events-none transition-colors shadow-lg shadow-amber-500/20"
          >
            <span>Next Step</span>
            <ChevronRight className="w-4 h-4" />
          </button>

          <button
            onClick={onClose}
            className="p-2 rounded-lg bg-slate-900 border border-slate-800 text-slate-400 hover:text-white transition-colors"
            title="Exit Learning Mode"
          >
            <X className="w-4 h-4" />
          </button>
        </div>
      </div>
    </div>
  );
};
