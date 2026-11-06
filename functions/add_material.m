function add_material(name, k, rho, cp, isFluid, mu, Pr)
% ADD_MATERIAL adds a fluid or solid material for use in ThermalFEA

material.name = name;
material.k = k;
material.rho = rho;
material.cp = cp;
material.isFluid = isFluid;

if isFluid
    material.mu = mu;
    material.Pr = Pr;
else
    material.mu = 0;
    material.Pr = 0;
end

% Get the full path of the current script
scriptPath = mfilename('fullpath');  % e.g., /home/user/project/scripts/myScript

% Get the directory containing the script
scriptDir = fileparts(scriptPath);   % e.g., /home/user/project/scripts

% Go up one directory and into a sibling directory
targetDir = fullfile(scriptDir, '..', 'resources');  % e.g., /home/user/project/data

% Optionally resolve the path (removes the '..')
targetDir = fullfile(targetDir);  % or use: cd(targetDir)

filename = name + '.mat';

save(fullfile(targetDir, filename), 'material');
end