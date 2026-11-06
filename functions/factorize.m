function [LD, A_sys, q_perm, scale] = factorize(K_cond, M_mass, K_conv, meshparams, simparams)
% FACTORIZE  Assemble system matrix and build incomplete Cholesky preconditioner.
%   A_sys = M_mass + dt*(K_cond + K_conv)
%
%   Uses diagonal (Jacobi) scaling before ichol to improve preconditioner
%   quality on poorly-scaled thermal systems. The scale vector is returned
%   so solve_transient can apply it consistently to the RHS each step.
%
%   Returns:
%     LD      - ichol factor of the scaled, reordered system
%     A_sys   - unreordered, UNSCALED system matrix (solve_transient scales
%               it via scale vector — avoids storing a second large matrix)
%     q_perm  - AMD reordering permutation
%     scale   - nNodes x 1 diagonal scaling vector (1/sqrt(diag(A_sys)))
%
%   Cache invalidation: regenerates if dt or ichol_droptol changes.

    needs_factor = true;

    if ~isfield(simparams, 'ichol_droptol')
        simparams.ichol_droptol = 1e-4;
    end

    if exist(meshparams.factor_cache, 'file')
        cached = load(meshparams.factor_cache, 'dt_cached', 'droptol_cached');
        dt_match  = (cached.dt_cached      == simparams.dt);
        tol_match = (cached.droptol_cached == simparams.ichol_droptol);
        if dt_match && tol_match
            fprintf('Loading cached preconditioner (dt=%.4f, droptol=%.1e)...\n', ...
                simparams.dt, simparams.ichol_droptol);
            s = load(meshparams.factor_cache, 'LD', 'A_sys', 'q_perm', 'scale');
            LD = s.LD; A_sys = s.A_sys; q_perm = s.q_perm; scale = s.scale;
            fprintf('Loaded: A_sys %dx%d, nnz=%d, LD nnz=%d\n', ...
                size(A_sys,1), size(A_sys,2), nnz(A_sys), nnz(LD));
            needs_factor = false;
        else
            fprintf('Cache stale (dt: %g->%g, droptol: %g->%g) — regenerating...\n', ...
                cached.dt_cached, simparams.dt, ...
                cached.droptol_cached, simparams.ichol_droptol);
        end
    end

    if needs_factor
        fprintf('Building system matrix and ichol preconditioner...\n');
        tic;

        A_sys  = M_mass + simparams.dt * (K_cond + K_conv);
        q_perm = amd(A_sys);

        fprintf('A_sys: %dx%d, nnz=%d, density=%.4f%%\n', ...
            size(A_sys,1), size(A_sys,2), nnz(A_sys), ...
            100*nnz(A_sys)/numel(A_sys));

        %% --- Diagonal scaling (Jacobi) ---
        % Scales A to have unit diagonal: A_scaled = D^-1/2 * A * D^-1/2
        % where D = diag(A). This brings the 4-decade diagonal spread down
        % to O(1) so ichol sees a well-conditioned matrix.
        % scale = 1/sqrt(diag(A)) is applied to both sides symmetrically.
        d     = full(diag(A_sys));
        scale = 1 ./ sqrt(max(abs(d), eps));   % guard against zeros

        S           = spdiags(scale, 0, length(scale), length(scale));
        A_scaled    = S * A_sys * S;

        fprintf('Diagonal scaling: diag range before=[%.2e, %.2e]  after=[%.2e, %.2e]\n', ...
            min(d), max(d), min(full(diag(A_scaled))), max(full(diag(A_scaled))));

        %% --- Symmetrize and reorder ---
        A_sym       = (A_scaled + A_scaled') / 2;
        A_reordered = A_sym(q_perm, q_perm);

        diag_max = max(full(diag(A_reordered)));

        %% --- ichol ---
        opts.type     = 'ict';
        opts.droptol  = simparams.ichol_droptol;
        opts.michol   = 'off';
        opts.diagcomp = 1e-3 * diag_max;   % small preemptive shift

        fprintf('ichol: droptol=%.1e  diagcomp=%.3e\n', opts.droptol, opts.diagcomp);

        max_tries = 5;
        for attempt = 1:max_tries
            try
                LD = ichol(A_reordered, opts);
                fprintf('  ichol succeeded on attempt %d (diagcomp=%.2e)\n', ...
                    attempt, opts.diagcomp);
                break;
            catch err
                if attempt == max_tries
                    error('factorize: ichol failed after %d attempts.\n  Last error: %s\n  Try increasing simparams.ichol_droptol.', ...
                        max_tries, err.message);
                end
                opts.diagcomp = opts.diagcomp * 10;
                fprintf('  ichol failed (%s) — retrying with diagcomp=%.2e\n', ...
                    err.message, opts.diagcomp);
            end
        end

        fprintf('Preconditioner built in %.1f s\n', toc);
        fprintf('LD nnz=%d  (fill ratio vs A_sys: %.1fx)\n', nnz(LD), nnz(LD)/nnz(A_sys));

        dt_cached      = simparams.dt;
        droptol_cached = simparams.ichol_droptol;
        save(meshparams.factor_cache, 'LD', 'A_sys', 'q_perm', 'scale', ...
            'dt_cached', 'droptol_cached', '-v7.3');
        fprintf('Preconditioner cached to %s\n', meshparams.factor_cache);
    end
end