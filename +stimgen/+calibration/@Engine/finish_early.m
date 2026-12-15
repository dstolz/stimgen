function finish_early(obj)
% finish_early(obj)
% Ask a fit_shaped_filter run in progress to stop where it is and keep what
% it has.
%
% Unlike cancel(), which aborts a run and discards it, this ends the fit
% cleanly: the measurement in progress completes, no further filter is
% designed, and the best iteration measured so far is stored exactly as a
% fit that ran out of iterations would store it, with stopReason
% "stoppedEarly". Asked for before any filter has been measured, the run
% ends with the speaker's response alone and stores nothing.
%
% Typically called from a GUI button or from the fit's IterationFcn. A
% request made while no fit is running does nothing: each fit clears it when
% it starts.
%
% See also: stimgen.calibration.Engine/fit_shaped_filter,
%           stimgen.calibration.Engine/cancel
obj.FinishRequested_ = true;
end
