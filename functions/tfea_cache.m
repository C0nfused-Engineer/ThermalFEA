function varargout = tfea_cache(action, varargin)
% TFEA_CACHE  Hash-aware cache manager for the ThermalFEA pipeline.
%
%   Cache layout (all files live in the project's cache/ folder):
%
%     mesh.mat          — gmsh_load output + setup_volumes + mesh_classify
%     assembly.mat      — assemble() output (K, M, f_conv, K_conv)
%     factorize.mat     — factorize() output (LD, A_sys, q_perm, scale)
%     results.mat       — solve_transient + post-process output
%
%   Each .mat also stores a 'cache_hash' field (MD5-style via DataHash)
%   computed from the inputs that produced it.  Before loading, the caller
%   recomputes the same hash from current inputs; a mismatch => stale.
%
%   API
%   ---
%     info  = tfea_cache('info',  project_dir)
%             Returns struct with fields: mesh, assembly, factorize, results
%             Each sub-struct:  .path .exists .valid .hash_match .size_mb .date
%
%     ok    = tfea_cache('valid', project_dir, stage, inputs_struct)
%             Returns true if the cache for 'stage' exists AND its stored
%             hash matches hash_inputs(inputs_struct).
%
%     data  = tfea_cache('load',  project_dir, stage)
%             Loads and returns the cached struct (minus the cache_hash field).
%
%             tfea_cache('save',  project_dir, stage, data, inputs_struct)
%             Saves data with an embedded hash.
%
%             tfea_cache('delete', project_dir, stage)
%             Deletes one cache file.
%
%             tfea_cache('delete_all', project_dir)
%             Deletes all four cache files.
%
%             tfea_cache('delete_downstream', project_dir, stage)
%             Deletes 'stage' and all later stages.

    cache_dir = fullfile(varargin{1}, 'cache');

    STAGES = {'mesh', 'assembly', 'factorize', 'results'};
    FILES  = {'mesh.mat', 'assembly.mat', 'factorize.mat', 'results.mat'};

    switch lower(action)

        % ------------------------------------------------------------------
        case 'info'
            info = struct();
            for i = 1:length(STAGES)
                s      = STAGES{i};
                fpath  = fullfile(cache_dir, FILES{i});
                si     = struct();
                si.path   = fpath;
                si.exists = logical(exist(fpath, 'file'));
                si.valid  = false;
                si.hash_match = false;
                si.size_mb = 0;
                si.date    = '';
                if si.exists
                    d = dir(fpath);
                    si.size_mb = d.bytes / 1e6;
                    si.date    = d.date;
                    si.valid   = true;   % existence => valid until hash checked
                end
                info.(s) = si;
            end
            varargout{1} = info;

        % ------------------------------------------------------------------
        case 'valid'
            stage  = varargin{2};
            inputs = varargin{3};
            fpath  = fullfile(cache_dir, cache_file(stage, FILES, STAGES));
            if ~exist(fpath, 'file')
                varargout{1} = false;
                return;
            end
            try
                tmp    = load(fpath, 'cache_data');
                stored = tmp.cache_data.cache_hash;
                wanted = compute_hash(inputs);
                varargout{1} = strcmp(stored, wanted);
            catch
                varargout{1} = false;
            end

        % ------------------------------------------------------------------
        case 'load'
            stage = varargin{2};
            fpath = fullfile(cache_dir, cache_file(stage, FILES, STAGES));
            tmp   = load(fpath, 'cache_data');
            raw   = tmp.cache_data;
            if isfield(raw, 'cache_hash'); raw = rmfield(raw, 'cache_hash'); end
            varargout{1} = raw;

        % ------------------------------------------------------------------
        case 'save'
            stage  = varargin{2};
            data   = varargin{3};
            inputs = varargin{4};
            if ~exist(cache_dir, 'dir'); mkdir(cache_dir); end
            fpath  = fullfile(cache_dir, cache_file(stage, FILES, STAGES));
            % Embed the hash directly into the data struct, then save the
            % whole struct as a single variable 'cache_data'.  This avoids
            % the assignin/caller-workspace trick which does not work when
            % save() is called from inside a nested function.
            data.cache_hash = compute_hash(inputs);
            cache_data = data; %#ok<NASGU>
            save(fpath, 'cache_data', '-v7.3');

        % ------------------------------------------------------------------
        case 'delete'
            stage = varargin{2};
            fpath = fullfile(cache_dir, cache_file(stage, FILES, STAGES));
            if exist(fpath, 'file'); delete(fpath); end

        % ------------------------------------------------------------------
        case 'delete_all'
            for i = 1:length(FILES)
                fpath = fullfile(cache_dir, FILES{i});
                if exist(fpath, 'file'); delete(fpath); end
            end

        % ------------------------------------------------------------------
        case 'delete_downstream'
            stage = varargin{2};
            idx   = find(strcmp(STAGES, stage));
            if isempty(idx); return; end
            for i = idx:length(STAGES)
                fpath = fullfile(cache_dir, FILES{i});
                if exist(fpath, 'file'); delete(fpath); end
            end

        otherwise
            error('tfea_cache: unknown action "%s"', action);
    end
end


% -------------------------------------------------------------------------
function h = compute_hash(s)
% Compute a lightweight but collision-resistant hash of an inputs struct.
% Uses a JSON-style serialisation then an MD5 digest via Java.
    try
        str = struct2hashstr(s);
        md  = java.security.MessageDigest.getInstance('MD5');
        md.update(uint8(str));
        bytes = typecast(md.digest(), 'uint8');
        h = sprintf('%02x', bytes);
    catch
        % Fallback: use sum of serialised bytes
        str = struct2hashstr(s);
        h   = sprintf('%d', sum(double(str)));
    end
end

function str = struct2hashstr(v)
% Recursively serialise a value to a deterministic string.
    if isstruct(v)
        fn  = sort(fieldnames(v));
        str = '{';
        for i = 1:numel(fn)
            str = [str fn{i} ':' struct2hashstr(v.(fn{i})) ',']; %#ok<AGROW>
        end
        str = [str '}'];
    elseif isnumeric(v) || islogical(v)
        str = mat2str(v, 6);
    elseif ischar(v)
        str = v;
    elseif iscell(v)
        str = '[';
        for i = 1:numel(v)
            str = [str struct2hashstr(v{i}) ',']; %#ok<AGROW>
        end
        str = [str ']'];
    else
        str = class(v);
    end
end

function fname = cache_file(stage, FILES, STAGES)
    idx = find(strcmp(STAGES, stage));
    if isempty(idx)
        error('tfea_cache: unknown stage "%s"', stage);
    end
    fname = FILES{idx};
end